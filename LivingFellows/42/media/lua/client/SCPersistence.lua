-- SPDX-License-Identifier: MIT

require "SCLifecycle"

require "SCNamespace"
require "SCCampJobs"
require "SCCall"
require "SCStableValue"
require "SCSaveSections"
require "SCNativeList"
require "SCConfig"
require "SCRegistry"
require "SCForceEntryState"
require "SCVitals"
require "SCDiagnostics"
require "SCExpeditionNotes"

local SC = LivingFellows
SC.Persistence = SC.Persistence or {}

local persistence = SC.Persistence
local pending = {}
local missingOrderNotices = {}
local pendingOrder = {}
local lastDocument = nil
local saveBlockedReason = nil
local restoreCommitted = false
local restoreFailureReason = "restore has not committed"
local worldStore = nil
local scheduledSave = nil
local scheduledSaveRetryAt = 0
local activeRemoteCampDraft = nil
local captureYieldHook = nil
local remoteArrival = nil
local completedRemoteArrivalToken = nil

local function driverKeySaveReady()
    if SC.Vehicle and type(SC.Vehicle.validateDriverKeyRecovery) == "function" then
        return SC.Vehicle.validateDriverKeyRecovery()
    end
    return true
end

local function captureYieldPoint()
    if captureYieldHook ~= nil then captureYieldHook() end
end
local quarantined = { companions = {}, factionActors = {}, subsystems = {} }
local targetedWorkKinds = { barricade = true, remove_barricade = true, dismantle = true, force_open = true }
local defaultDetachedMarkerKeys = {
    id = "LF_TradeRecoveryId",
    state = "LF_TradeRecoveryState",
    build = "LF_TradeRecoveryBuildId",
}
local itemFactsScratch = {}
local itemTitles = {}
local nativeAnimals = {
    getters = { ["Base.Animal"] = "getAnimal", ["Base.CorpseAnimal"] = "getByteData" },
    -- The bridge accepts at most 262144 raw bytes. Native GlobalModData uses
    -- signed-short string lengths, so store the Base64 in smaller ASCII parts.
    chunkSize = 16384,
    encodedLimit = 349540,
    quarantineByActor = setmetatable({}, { __mode = "k" }),
}

local function detachedMarkerKeys(source)
    if source == nil then return defaultDetachedMarkerKeys end
    if type(source) ~= "table" then return nil end
    local result = { id = source.id, state = source.state, build = source.build }
    for _, key in ipairs({ "id", "state", "build" }) do
        if type(result[key]) ~= "string" or result[key] == "" or #result[key] > 96
            or not string.match(result[key], "^LF_[%w_]+$") then return nil end
    end
    return result
end

local function detachedIgnoredKeys(source)
    local keys = detachedMarkerKeys(source)
    if not keys then return nil end
    return { [keys.id] = true, [keys.state] = true, [keys.build] = true }
end

local function method(object, name)
    local ok, callback = SC.Call.resolve(object, name)
    return ok and callback or nil
end

local function invoke(object, name, ...)
    return SC.Call.method(object, name, ...)
end

local function staticInvoke(object, name, ...)
    return SC.Call.static(object, name, ...)
end

function nativeAnimals.copyChunks(source)
    if type(source) ~= "table" then return nil, "invalid native animal payload" end
    local chunks, count, last, length = {}, 0, 0, 0
    local chunkLimit = math.ceil(nativeAnimals.encodedLimit / nativeAnimals.chunkSize)
    for key, chunk in pairs(source) do
        if type(key) ~= "number" or key < 1 or key > chunkLimit or key % 1 ~= 0
            or type(chunk) ~= "string" or #chunk == 0 or #chunk > nativeAnimals.chunkSize then
            return nil, "invalid native animal payload chunk"
        end
        chunks[key] = chunk
        count, last, length = count + 1, math.max(last, key), length + #chunk
    end
    if last == 0 or count ~= last or length > nativeAnimals.encodedLimit then
        return nil, "invalid native animal payload size"
    end
    for index = 1, last - 1 do
        if #chunks[index] ~= nativeAnimals.chunkSize then return nil, "invalid native animal payload split" end
    end
    local payload = table.concat(chunks)
    local version, base64 = string.match(payload, "^(%d+):([A-Za-z0-9+/]+=?=?)$")
    if not version or #version > 10 or tonumber(version) < 1 or #base64 % 4 ~= 0 then
        return nil, "invalid native animal payload encoding"
    end
    return chunks
end

function nativeAnimals.isLegacyShell(entry)
    return entry.type == "Base.Animal" and entry.nativeAnimal == nil
end

function nativeAnimals.capture(item, getter, modData)
    local readable, embedded = invoke(item, getter)
    if not readable then return nil, "embedded native animal state is unavailable" end
    -- Legacy inventory snapshots could already contain an empty shell. Keep
    -- their old type-only representation without fabricating an animal.
    if embedded == nil then return nil end
    if type(modData) ~= "table" then return nil, "native animal item modData is unavailable" end
    -- Store item modData once through the regular bounded copier. In particular,
    -- the recovery ledger's transient markers must not change the binary state.
    local metadata = {}
    for key, value in pairs(modData) do metadata[key] = value end
    for key in pairs(metadata) do modData[key] = nil end
    local called, packed, payload = pcall(staticInvoke, SCBridge, "packTerminalItem", item)
    for key, value in pairs(metadata) do modData[key] = value end
    if not called or not packed or type(payload) ~= "string" or #payload > nativeAnimals.encodedLimit then
        return nil, "embedded native animal could not be saved"
    end
    local chunks = {}
    for first = 1, #payload, nativeAnimals.chunkSize do
        chunks[#chunks + 1] = string.sub(payload, first, first + nativeAnimals.chunkSize - 1)
    end
    return nativeAnimals.copyChunks(chunks)
end

function nativeAnimals.verifyObject(item, entry, expectedOwner)
    local typed, fullType = invoke(item, "getFullType")
    local embeddedOk, embedded = invoke(item, nativeAnimals.getters[entry.type])
    local ownerOk, owner = invoke(item, "getContainer")
    local worldOk, world = invoke(item, "getWorldItem")
    if not typed or fullType ~= entry.type or not embeddedOk or embedded == nil
        or not ownerOk or owner ~= expectedOwner or not worldOk or world ~= nil then
        return false, "decoded native animal payload has the wrong type or state"
    end
    local identified, nativeId = invoke(item, "getID")
    if not identified or nativeId ~= entry.nativeAnimalId or entry.nativeId and nativeId ~= entry.nativeId then
        return false, "decoded native animal identity differs"
    end
    return true
end

function nativeAnimals.create(entry)
    local unpacked, item = staticInvoke(SCBridge, "unpackTerminalItem", table.concat(entry.nativeAnimal))
    if not unpacked or item == nil then return nil, "embedded native animal could not be restored" end
    local verified, reason = nativeAnimals.verifyObject(item, entry)
    if not verified then return nil, reason end
    return item
end

local function fieldValue(object, name)
    if object == nil then return false, nil end
    local ok, value = pcall(function() return object[name] end)
    return ok, value
end

local function finite(value, fallback)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return fallback
    end
    return value
end

function nativeAnimals.validId(id)
    return type(id) == "number" and id >= -2147483648 and id <= 2147483647 and id % 1 == 0
end

function nativeAnimals.captureExactId(item, entry, context)
    -- NativeList.get may be the final argument and also return its availability
    -- Boolean. Only an explicit context table carries native-ID policy.
    if type(context) ~= "table" or context.preserveNativeIds ~= true then return entry end
    local idOkay, nativeId = invoke(item, "getID")
    nativeId = finite(nativeId, nil)
    if not idOkay or not nativeAnimals.validId(nativeId) or not method(item, "setID") then
        return nil, "exact inventory item has no restorable native identity"
    end
    if context.nativeIds then
        if context.nativeIds[nativeId] then return nil, "duplicate captured native item identity" end
        context.nativeIds[nativeId] = true
    end
    entry.nativeId = nativeId
    return entry
end

local function text(value, fallback, limit)
    value = value ~= nil and tostring(value) or tostring(fallback or "")
    value = string.gsub(value, "[%c]", "")
    if #value > limit then
        value = string.sub(value, 1, limit)
    end
    return value
end

local function stableCopy(value, depth, maximum, path, foreignScalars)
    return SC.StableValue.copyStrict(value, {
        maxDepth = depth, maxEntries = maximum, path = path or "$",
        foreignScalars = foreignScalars == true,
    })
end

local function documentEntryLimit()
    return math.max(1, math.floor(SC.Config.get("persistenceMaxDocumentEntries")))
end

local function documentDepthLimit()
    -- Each nested inventory node adds both a node table and a children list
    -- below the document envelope. Honour the configured inventory depth at
    -- its exact boundary rather than imposing a shallower generic copy limit.
    local inventoryDepth = math.max(1, math.floor(SC.Config.get("persistenceMaxInventoryDepth")))
    return math.max(32, 10 + inventoryDepth * 2)
end

local function sortedKeys(source)
    local result = {}
    if type(source) ~= "table" then return result end
    for key in pairs(source) do result[#result + 1] = key end
    table.sort(result, function(left, right)
        local leftType, rightType = type(left), type(right)
        if leftType ~= rightType then return leftType < rightType end
        if leftType == "number" then return left < right end
        return tostring(left) < tostring(right)
    end)
    return result
end

local function blockSave(document, reason)
    lastDocument = document
    saveBlockedReason = tostring(reason or "save document restore did not commit")
    restoreCommitted = false
    restoreFailureReason = saveBlockedReason
    return false, saveBlockedReason
end

local function cancelEntryTicket(id, entry, context)
    if type(entry) ~= "table" or entry.spawnTicket == nil then return true end
    if SC.Actor == nil or type(SC.Actor.cancelSpawn) ~= "function" then
        return false, tostring(context or "pending replacement")
            .. " cannot cancel spawn ticket for " .. tostring(id)
            .. ": actor cancellation API is unavailable"
    end
    local called, cancelled, reason = SC.Call.protected(
        SC.Actor.cancelSpawn, entry.spawnTicket)
    if not called or cancelled ~= true then
        return false, tostring(context or "pending replacement")
            .. " cannot cancel spawn ticket for " .. tostring(id) .. ": "
            .. tostring(called and (reason or cancelled) or cancelled)
    end
    -- Only release the Lua ticket reference after its owner confirmed that the
    -- native/deferred request no longer exists. The record remains pending
    -- until the caller commits its larger transaction.
    entry.spawnTicket = nil
    entry.status = "pending"
    entry.failureClass = nil
    entry.nextAt = 0
    return true
end

local function cancelWorkSteps(reason)
    local steps = SC.WorkSteps
    if steps and steps.hasActive() then return steps.cancelAll(reason) end
    return true
end

local function preparePendingCancellation(context)
    for _, id in ipairs(sortedKeys(pending)) do
        local cancelled, reason = cancelEntryTicket(id, pending[id], context)
        if not cancelled then return false, reason end
    end
    return cancelWorkSteps("restore_boundary")
end

local function copyList(source, limit, path)
    local result = {}
    if type(source) ~= "table" then
        return result
    end
    limit = math.max(0, math.floor(tonumber(limit) or 0))
    path = tostring(path or "$")
    local indices = {}
    for index in pairs(source) do
        if type(index) ~= "number" or index ~= math.floor(index) or index < 1 then
            return nil, path .. " has an unsupported list key: " .. tostring(index)
        end
        if index > limit then
            return nil, path .. " index " .. tostring(index)
                .. " exceeds the configured maximum " .. tostring(limit)
        end
        indices[#indices + 1] = index
        if #indices > limit then
            return nil, path .. " contains more than the configured maximum "
                .. tostring(limit) .. " entries"
        end
    end
    table.sort(indices)
    for _, index in ipairs(indices) do
        local copy, reason = stableCopy(source[index], 4, 128,
            path .. "[" .. tostring(index) .. "]")
        if reason ~= nil then return nil, reason end
        result[index] = copy
    end
    return result, nil, #indices
end

local function hasEntries(value)
    if type(value) ~= "table" then return false end
    for _ in pairs(value) do return true end
    return false
end

local listSize = SC.NativeList.size
local listGet = SC.NativeList.get

-- Scheduled captures yield between items, so a companion can drop, equip or
-- consume an item while its lists are being walked. Re-read the live size on
-- every step: a shrunken list is ordinary churn for the actor retry barrier,
-- never a Java IndexOutOfBoundsException from ArrayList.get().
local function liveListItem(list, index)
    if index >= listSize(list) then return nil, false end
    return listGet(list, index)
end

local function coordinatesOf(source, zFallback)
    local xOk, x = invoke(source, "getX")
    local yOk, y = invoke(source, "getY")
    local zOk, z = invoke(source, "getZ")
    if not xOk or not yOk then
        return nil
    end
    return {
        x = finite(x, nil),
        y = finite(y, nil),
        z = zOk and finite(z, zFallback) or zFallback,
    }
end

local function positionOf(actor)
    local squareOk, square = invoke(actor, "getCurrentSquare")
    return coordinatesOf(squareOk and square or actor, 0)
end

local function copiedPosition(value)
    if type(value) ~= "table" then return nil end
    local x, y, z = finite(value.x, nil), finite(value.y, nil), finite(value.z, nil)
    if x == nil or y == nil or z == nil then return nil end
    return { x = x, y = y, z = z }
end

local function copyRestoreCamp(area)
    if type(area) ~= "table" then return nil end
    for _, axis in ipairs({"x1", "y1", "x2", "y2", "z"}) do
        local value = area[axis]
        local low, high = 0, 30000
        if axis == "z" then low, high = -32, 31 end
        if type(value) ~= "number" or value < low or value > high
            or value ~= math.floor(value) then return nil end
    end
    if area.x1 > area.x2 or area.y1 > area.y2 then return nil end
    return {x1 = area.x1, y1 = area.y1, x2 = area.x2, y2 = area.y2, z = area.z}
end

local function atRestoreCamp(position, area)
    return position ~= nil and position.z == area.z
        and type(position.x) == "number" and position.x >= area.x1 and position.x <= area.x2
        and type(position.y) == "number" and position.y >= area.y1 and position.y <= area.y2
end

local climbPositionReason = "native climb has no verified landing"

local function wholeFloorPosition(position)
    return position ~= nil and position.x ~= nil and position.y ~= nil and position.z ~= nil
        and position.x % 1 == 0 and position.y % 1 == 0 and position.z % 1 == 0
end

local rescueData = {
    invalidPosition = "invalid rescue put-down position",
    blocked = "resting position no longer clear",
    worldSave = {},
}

function rescueData.point(point)
    return type(point) == "table" and type(point.x) == "number" and type(point.y) == "number"
        and type(point.z) == "number" and point.z % 1 == 0
        and point.x >= 0 and point.x <= 30000 and point.y >= 0 and point.y <= 30000
        and point.z >= -32 and point.z <= 31
end

local function climbSaveAnchor(record, current)
    local runtime = record.runtime
    -- The bridge resolves the immutable departure tile and verifies its floor.
    -- Remember it so an unloading chunk cannot invalidate an already sampled anchor.
    local readable, entry = invoke(record.actor, "getCompanionVerticalClimbEntrySquare")
    local anchor = readable and entry ~= nil and coordinatesOf(entry) or nil
    if wholeFloorPosition(anchor) then
        runtime.climbSaveAnchor = anchor
    elseif runtime.climbSaveAnchor == nil and SC.GameplayUtil and type(SC.GameplayUtil.gridSquare) == "function" then
        -- A climb first observed after dispatch may have no native entry proof.
        -- An older health-verified position is safe here only on exact loaded footing.
        local previous = copiedPosition(runtime.lastStablePosition)
        if wholeFloorPosition(previous) then
            local square = SC.GameplayUtil.gridSquare(previous.x, previous.y, previous.z)
            local floorOk, floor = invoke(square, "TreatAsSolidFloor")
            if floorOk and floor == true then runtime.climbSaveAnchor = previous end
        end
    end
    anchor = runtime.climbSaveAnchor
    if anchor == nil then return nil end
    local previous = runtime.lastStablePosition
    if type(previous) ~= "table" or previous.x ~= anchor.x or previous.y ~= anchor.y or previous.z ~= anchor.z then
        runtime.lastStablePosition = copiedPosition(anchor)
        runtime.lastStablePositionAt = current
    end
    return copiedPosition(anchor)
end

-- Only a native actor that is still attached to its current square is allowed to
-- advance the durable position. OnSave may run after the world has begun removing
-- moving objects; getCurrentSquare()/coordinates can still return a plausible but
-- transient tile at that point. Keep the last position proven by the native health
-- contract so a shutdown membership dip cannot become a load-time relocation.
function persistence.noteStablePosition(record, current)
    if type(record) ~= "table" or record.actor == nil then
        return nil, "active actor is required"
    end
    record.runtime = type(record.runtime) == "table" and record.runtime or {}
    current = finite(current, nil) or (type(getTimestampMs) == "function"
        and select(2, pcall(getTimestampMs))) or 0
    current = finite(current, 0)
    -- A held patient may occupy the same tile as the helper. Only the rescue
    -- owner can identify a verified place to put them down on reload.
    if record.rescueLeg ~= nil and SC.Rescue and type(SC.Rescue.savePosition) == "function" then
        local ok, point, reason, saveOnly = pcall(SC.Rescue.savePosition, record, record.actor)
        if ok and point == nil and reason == "no safe landing" then
            return nil, rescueData.invalidPosition, nil, true
        end
        if not ok or point == nil and reason ~= nil or point ~= nil and not rescueData.point(point) then
            return nil, rescueData.invalidPosition
        end
        if point then
            -- A checked fallback for the document is not a live relocation.
            if saveOnly then return copiedPosition(point) end
            record.runtime.lastStablePosition = copiedPosition(point)
            record.runtime.lastStablePositionAt = current
            return copiedPosition(point)
        end
    end
    local climbOk, climbProtected = invoke(record.actor, "isCompanionVerticalClimbProtected")
    if climbOk and climbProtected == true then
        return nil, climbPositionReason, climbSaveAnchor(record, current)
    end
    record.runtime.climbSaveAnchor = nil
    if current < finite(record.runtime.positionUnstableUntil, 0) then
        return nil, "native position is settling"
    end
    if SC.Actor and type(SC.Actor.validateNative) == "function" then
        local called, healthy = pcall(SC.Actor.validateNative, record.actor)
        if not called or healthy ~= true then return nil, "native position is not healthy" end
    end
    local squareOk, square = invoke(record.actor, "getCurrentSquare")
    if not squareOk or square == nil then return nil, "native square is unavailable" end
    local position
    if record.rescueLeg ~= nil then
        -- Grid coordinates lose up to half a tile beside a bed or doorway.
        -- Only accept the patient's measured point on the verified floor.
        position = coordinatesOf(record.actor)
        local tile = coordinatesOf(square)
        if not rescueData.point(position) or not tile or math.floor(position.x) ~= tile.x
            or math.floor(position.y) ~= tile.y or position.z ~= tile.z then
            return nil, rescueData.invalidPosition
        end
    else
        position = positionOf(record.actor)
    end
    if position == nil or position.x == nil or position.y == nil then
        return nil, "native position is unavailable"
    end
    record.runtime.lastStablePosition = copiedPosition(position)
    record.runtime.lastStablePositionAt = current
    return copiedPosition(position)
end

local function capturePosition(record, actor, options)
    local verified, reason, climbAnchor, blocked = persistence.noteStablePosition(record)
    if verified ~= nil then return verified end
    if reason == rescueData.invalidPosition then
        -- A pending restore can wait on a witnessed seat. Health samples,
        -- hibernation and all other captures still require a safe post now.
        if blocked and options == rescueData.worldSave and SC.Rescue.dormantPosition then
            local read, point = pcall(SC.Rescue.dormantPosition, record, actor)
            if read and rescueData.point(point) then return copiedPosition(point) end
        end
        return nil, reason
    end
    if reason == climbPositionReason then
        return climbAnchor, climbAnchor and "last_verified_position" or reason
    end
    local fallback = copiedPosition(type(record.runtime) == "table"
        and record.runtime.lastStablePosition or nil)
    if fallback ~= nil then return fallback, "last_verified_position" end
    return nil, reason or "actor has no verified stable position"
end
persistence._capturePositionForTests = capturePosition

local function captureColor(color)
    if color == nil then return nil end
    local redOk, red = invoke(color, "getRedFloat")
    local greenOk, green = invoke(color, "getGreenFloat")
    local blueOk, blue = invoke(color, "getBlueFloat")
    local alphaOk, alpha = invoke(color, "getAlphaFloat")
    if not redOk or not greenOk or not blueOk then return nil end
    return {
        r = finite(red, 0), g = finite(green, 0), b = finite(blue, 0),
        a = alphaOk and finite(alpha, 1) or 1,
    }
end

local function immutableColor(saved)
    if type(saved) ~= "table" then return nil, "saved appearance color is invalid" end
    local immutable = type(_G) == "table" and rawget(_G, "ImmutableColor") or nil
    local created, color = staticInvoke(immutable, "new",
        finite(saved.r, 0), finite(saved.g, 0), finite(saved.b, 0), finite(saved.a, 1))
    if not created or color == nil then
        return nil, "native immutable color API is unavailable"
    end
    return color
end

local function humanVisual(actor)
    local visualOk, visual = invoke(actor, "getHumanVisual")
    if visualOk and visual ~= nil then return visual end
    visualOk, visual = invoke(actor, "getVisual")
    if visualOk and visual ~= nil then return visual end
    local descriptorOk, descriptor = invoke(actor, "getDescriptor")
    if descriptorOk and descriptor ~= nil then
        visualOk, visual = invoke(descriptor, "getHumanVisual")
        if visualOk and visual ~= nil then return visual end
    end
    return nil
end

local function captureAppearance(actor)
    local visual = humanVisual(actor)
    if visual == nil then return nil end
    local result = {}
    local populated = false
    local function scalar(field, getter, kind)
        local ok, value = invoke(visual, getter)
        if not ok or value == nil then return end
        if kind == "integer" then
            result[field] = math.floor(finite(value, 0))
        else
            result[field] = text(value, "", 96)
        end
        populated = true
    end
    scalar("hairModel", "getHairModel")
    scalar("beardModel", "getBeardModel")
    scalar("nonAttachedHair", "getNonAttachedHair")
    scalar("skinTexture", "getSkinTexture")
    scalar("skinTextureIndex", "getSkinTextureIndex", "integer")
    scalar("bodyHairIndex", "getBodyHairIndex", "integer")
    for _, entry in ipairs({
        { "hairColor", "getHairColor" },
        { "naturalHairColor", "getNaturalHairColor" },
        { "beardColor", "getBeardColor" },
        { "naturalBeardColor", "getNaturalBeardColor" },
        { "skinColor", "getSkinColor" },
    }) do
        local ok, color = invoke(visual, entry[2])
        if ok then
            local captured = captureColor(color)
            if captured ~= nil then
                result[entry[1]] = captured
                populated = true
            end
        end
    end
    return populated and result or nil
end
persistence._captureAppearanceForTests = captureAppearance

local function captureIdentity(record, actor)
    local source = type(record.identity) == "table" and record.identity or {}
    local names = SC.FolkIdentity and SC.FolkIdentity.savedNameText
        and SC.FolkIdentity.savedNameText(source.nameText) or nil
    local female = source.gender == "female" or source.gender == "woman"
    local result = {
        forename = names and names.forename and "Fellow" or text(source.forename, "Fellow", 48),
        surname = names and names.surname and "Survivor" or text(source.surname, "Survivor", 48),
        nameText = names,
        gender = female and "female" or "male",
        visualSeed = math.floor(finite(source.visualSeed, 0)),
        outfit = text(source.outfit, "", 96),
        appearance = captureAppearance(actor),
    }
    local descriptorOk, descriptor = invoke(actor, "getDescriptor")
    if descriptorOk and descriptor ~= nil then
        local ok, value = invoke(descriptor, "getForename")
        if (not names or not names.forename) and ok and value ~= nil then
            result.forename = text(value, result.forename, 48)
        end
        ok, value = invoke(descriptor, "getSurname")
        if (not names or not names.surname) and ok and value ~= nil then
            result.surname = text(value, result.surname, 48)
        end
        ok, value = invoke(descriptor, "isFemale")
        if ok then result.gender = value == true and "female" or "male" end
    end
    local outfitOk, outfit = invoke(actor, "getOutfitName")
    if outfitOk and outfit ~= nil and tostring(outfit) ~= "" then
        result.outfit = text(outfit, result.outfit, 96)
    end
    return result
end
persistence._captureIdentityForTests = captureIdentity

local scalarItemFields = {
    { key = "uses", getter = "getUses", setter = "setUses", kind = "integer" },
    { key = "age", getter = "getAge", setter = "setAge", kind = "number" },
    { key = "offAge", getter = "getOffAge", setter = "setOffAge", kind = "integer" },
    { key = "offAgeMax", getter = "getOffAgeMax", setter = "setOffAgeMax", kind = "integer" },
    { key = "bloodLevel", getter = "getBloodLevel", setter = "setBloodLevel", kind = "number" },
    { key = "dirtiness", getter = "getDirtiness", setter = "setDirtiness", kind = "number" },
    { key = "wetness", getter = "getWetness", setter = "setWetness", kind = "number" },
    { key = "repairs", getter = "getHaveBeenRepaired", setter = "setHaveBeenRepaired", kind = "integer" },
    { key = "cooked", getter = "isCooked", setter = "setCooked", kind = "boolean" },
    { key = "burnt", getter = "isBurnt", setter = "setBurnt", kind = "boolean" },
    { key = "frozen", getter = "isFrozen", setter = "setFrozen", kind = "boolean" },
    { key = "activated", getter = "isActivated", setter = "setActivated", kind = "boolean" },
}

-- InventoryItem exposes get/setCurrentUsesFloat even though those methods are
-- not an inverse pair for ordinary items (the base setter divides by useDelta).
-- Only DrainableComboItem implements the matching fractional-use contract.
local drainableItemFields = {
    { key = "currentUses", getter = "getCurrentUsesFloat", setter = "setCurrentUsesFloat", kind = "number" },
    { key = "usedDelta", getter = "getUsedDelta", setter = "setUsedDelta", kind = "number" },
}

-- Food carries mutable nutrition and portion data outside InventoryItem's
-- generic age/uses fields. Keep this codec explicit so a crafted or partly
-- eaten meal is not silently rebuilt with script defaults.
local foodItemFields = {
    { key = "baseHunger", getter = "getBaseHunger", setter = "setBaseHunger", kind = "number" },
    { key = "hungChange", getter = "getHungChange", setter = "setHungChange", kind = "number" },
    { key = "thirstChange", getter = "getThirstChangeUnmodified", setter = "setThirstChange", kind = "number" },
    { key = "boredomChange", getter = "getBoredomChangeUnmodified", setter = "setBoredomChange", kind = "number" },
    { key = "unhappyChange", getter = "getUnhappyChangeUnmodified", setter = "setUnhappyChange", kind = "number" },
    { key = "calories", getter = "getCalories", setter = "setCalories", kind = "number" },
    { key = "carbohydrates", getter = "getCarbohydrates", setter = "setCarbohydrates", kind = "number" },
    { key = "lipids", getter = "getLipids", setter = "setLipids", kind = "number" },
    { key = "proteins", getter = "getProteins", setter = "setProteins", kind = "number" },
    { key = "heat", getter = "getHeat", setter = "setHeat", kind = "number" },
    { key = "freezingTime", getter = "getFreezingTime", setter = "setFreezingTime", kind = "number" },
    { key = "poisonPower", getter = "getPoisonPower", setter = "setPoisonPower", kind = "integer" },
    { key = "poisonDetection", getter = "getPoisonDetectionLevel", setter = "setPoisonDetectionLevel", kind = "integer" },
    { key = "useForPoison", getter = "getUseForPoison", setter = "setUseForPoison", kind = "integer" },
    { key = "lastCookMinute", getter = "getLastCookMinute", setter = "setLastCookMinute", kind = "integer" },
    { key = "microwaved", getter = "isCookedInMicrowave", setter = "setCookedInMicrowave", kind = "boolean" },
    { key = "packaged", getter = "isPackaged", setter = "setPackaged", kind = "boolean" },
    { key = "dangerousUncooked", getter = "isbDangerousUncooked", setter = "setbDangerousUncooked", kind = "boolean" },
    { key = "removeNegativeWhenCooked", getter = "isRemoveNegativeEffectOnCooked", setter = "setRemoveNegativeEffectOnCooked", kind = "boolean" },
}

local function captureItemFields(item, fields)
    local result = {}
    for _, field in ipairs(fields) do
        local ok, value = false, nil
        if method(item, field.setter) ~= nil then ok, value = invoke(item, field.getter) end
        if ok then
            if field.kind == "boolean" and type(value) == "boolean" then
                result[field.key] = value
            elseif field.kind == "integer" and finite(value, nil) ~= nil then
                result[field.key] = math.floor(finite(value, 0))
            elseif field.kind == "number" and finite(value, nil) ~= nil then
                result[field.key] = finite(value, 0)
            end
        end
    end
    return hasEntries(result) and result or nil
end

local function isItemClass(item, className)
    if type(instanceof) ~= "function" then return false end
    local ok, result = pcall(instanceof, item, className)
    return ok and result == true
end

local function captureRadioState(item)
    if not isItemClass(item, "Radio") then return nil end
    local dataOk, data = invoke(item, "getDeviceData")
    if not dataOk or data == nil then return nil, "native radio data is unavailable" end
    local function required(name)
        local ok, value = invoke(data, name)
        if not ok or value == nil then error("radio state is unavailable: " .. name) end
        return value
    end
    local presets = required("getDevicePresets")
    local entriesOk, entries = invoke(presets, "getPresets")
    local maxOk, maximum = invoke(presets, "getMaxPresets")
    if not entriesOk or entries == nil or not maxOk
        or finite(maximum, nil) == nil then
        return nil, "native radio presets are unavailable"
    end
    maximum = math.floor(finite(maximum, 0))
    if maximum < 0 or maximum > 64 or listSize(entries) > maximum then
        return nil, "native radio preset count is invalid"
    end
    local saved = {
        hasBattery = required("getHasBattery") == true,
        power = finite(required("getPower"), nil),
        on = required("getIsTurnedOn") == true,
        channel = finite(required("getChannel"), nil),
        volume = finite(required("getDeviceVolume"), nil),
        presets = {},
    }
    if saved.power == nil or saved.power < 0 or saved.power > 1
        or saved.channel == nil or saved.channel ~= math.floor(saved.channel)
        or saved.volume == nil or saved.volume < 0 or saved.volume > 1 then
        return nil, "native radio state is invalid"
    end
    for index = 0, listSize(entries) - 1 do
        local entry = listGet(entries, index)
        local nameOk, name = invoke(entry, "getName")
        local frequencyOk, frequency = invoke(entry, "getFrequency")
        if not nameOk or not frequencyOk or type(name) ~= "string"
            or finite(frequency, nil) == nil then
            return nil, "native radio preset is invalid"
        end
        saved.presets[#saved.presets + 1] = {
            name = text(name, "", 64),
            frequency = math.floor(frequency),
        }
    end
    return saved
end

local function captureFluid(item)
    local fluidOk, fluid = invoke(item, "getFluidContainer")
    if not fluidOk or fluid == nil then return nil end
    local amountOk, amount = invoke(fluid, "getAmount")
    amount = amountOk and math.max(0, finite(amount, 0)) or 0
    local result = { amount = amount, fluids = {} }
    if amount <= 0 then return result end

    local sampleOk, sample = invoke(fluid, "createFluidSample")
    local sizeOk, size = false, nil
    if sampleOk then
        sizeOk, size = invoke(sample, "size")
    end
    if sizeOk and tonumber(size) then
        size = math.floor(tonumber(size))
        if size > 8 then
            invoke(sample, "release")
            return nil, "fluid mixture exceeds the persistence component limit"
        end
        for index = 0, size - 1 do
            local kindOk, kind = invoke(sample, "getFluid", index)
            local typeOk, fluidType = false, nil
            local partOk, partAmount = false, nil
            if kindOk and kind ~= nil then typeOk, fluidType = invoke(kind, "getFluidTypeString") end
            -- FluidInstance.getAmount() is public Java API but is not exposed
            -- to Kahlua in Build 42.20.4.  Asking the container for this known
            -- Fluid is both exact and Lua-exposed. Percentage is a compatible
            -- fallback for method-minimal test doubles and future API reshapes.
            if kindOk and kind ~= nil then
                partOk, partAmount = invoke(fluid, "getSpecificFluidAmount", kind)
            end
            if not partOk then
                local percentageOk, percentage = invoke(sample, "getPercentage", index)
                percentage = percentageOk and finite(percentage, nil) or nil
                if percentage ~= nil then
                    if percentage > 1 and percentage <= 100 then percentage = percentage / 100 end
                    partOk, partAmount = true, amount * math.max(0, percentage)
                end
            end
            if not typeOk or fluidType == nil or not partOk then
                invoke(sample, "release")
                return nil, "fluid mixture could not be represented"
            end
            result.fluids[#result.fluids + 1] = {
                type = text(fluidType, "", 96),
                amount = math.max(0, finite(partAmount, 0)),
            }
        end
        invoke(sample, "release")
        if #result.fluids > 0 then return result end
    elseif sampleOk and sample ~= nil then
        invoke(sample, "release")
    end

    local mixedOk, mixed = invoke(fluid, "isMixture")
    if mixedOk and mixed == true then
        return nil, "fluid mixture API is unavailable"
    end
    local primaryOk, primary = invoke(fluid, "getPrimaryFluid")
    local typeOk, fluidType = false, nil
    if primaryOk and primary ~= nil then typeOk, fluidType = invoke(primary, "getFluidTypeString") end
    if not typeOk or fluidType == nil then
        return nil, "non-empty fluid type is unavailable"
    end
    result.fluids[1] = { type = text(fluidType, "", 96), amount = amount }
    return result
end

local function captureItemVisual(item)
    local visualOk, visual = invoke(item, "getVisual")
    if not visualOk or visual == nil then return nil end
    local result = { parts = {} }
    local populated = false
    local clothingOk, clothing = invoke(item, "getClothingItem")
    local function scalar(field, getter, kind, argument, requiresArgument)
        if requiresArgument == true and argument == nil then return end
        local ok, value
        if requiresArgument == true then
            ok, value = invoke(visual, getter, argument)
        else
            ok, value = invoke(visual, getter)
        end
        if not ok or value == nil then return end
        if kind == "number" then value = finite(value, 0)
        elseif kind == "integer" then value = math.floor(finite(value, 0))
        else value = text(value, "", 128) end
        result[field], populated = value, true
    end
    scalar("baseTexture", "getBaseTexture", "integer")
    scalar("textureChoice", "getTextureChoice", "integer")
    scalar("hue", "getHue", "number")
    -- Build 42's ItemVisual:getDecal overload requires the ClothingItem
    -- definition. Calling it without that argument logs a Kahlua error and a
    -- full stack trace for every clothing item on every persistence capture.
    scalar("decal", "getDecal", "text", clothing, true)
    scalar("alternateModelName", "getAlternateModelName", "text")
    local tintOk, tint
    if clothingOk and clothing ~= nil then
        tintOk, tint = invoke(visual, "getTint", clothing)
    else
        tintOk, tint = invoke(visual, "getTint")
    end
    if tintOk then
        result.tint = captureColor(tint)
        populated = populated or result.tint ~= nil
    end

    local enum = type(_G) == "table" and rawget(_G, "BloodBodyPartType") or nil
    if enum == nil then return populated and result or nil end
    local maxOk, maximum = fieldValue(enum, "MAX")
    local indexOk, count = false, nil
    if maxOk and maximum ~= nil then indexOk, count = invoke(maximum, "index") end
    if not indexOk or not tonumber(count) then return populated and result or nil end
    for index = 0, math.min(math.floor(tonumber(count)), 32) - 1 do
        local partOk, part = staticInvoke(enum, "FromIndex", index)
        if partOk and part ~= nil then
            local entry = { index = index }
            local any = false
            for key, getter in pairs({
                blood = "getBlood", dirt = "getDirt", hole = "getHole",
                basicPatch = "getBasicPatch", denimPatch = "getDenimPatch",
                leatherPatch = "getLeatherPatch",
            }) do
                local valueOk, value = invoke(visual, getter, part)
                if valueOk and finite(value, 0) > 0 then
                    entry[key], any = finite(value, 0), true
                end
            end
            local patchOk, patch = invoke(item, "getPatchType", part)
            if patchOk and patch ~= nil then
                local fabricOk, fabric = invoke(patch, "getFabricType")
                local tailorOk, tailor = fieldValue(patch, "tailorLvl")
                local holeOk, hadHole = fieldValue(patch, "hasHole")
                if fabricOk and tailorOk and holeOk then
                    entry.patch = {
                        fabricType = math.floor(finite(fabric, 0)),
                        tailorLevel = math.floor(finite(tailor, 1)),
                        hadHole = hadHole == true,
                    }
                    any = true
                end
            end
            if any then result.parts[#result.parts + 1] = entry end
        end
    end
    return (populated or #result.parts > 0) and result or nil
end
persistence._captureItemVisualForTests = captureItemVisual

local function maskHas(mask, flag)
    return math.floor((tonumber(mask) or 0) / flag) % 2 >= 1
end

local requiredNativeScalarFields = {
    uses = true, age = true, offAge = true, offAgeMax = true,
    bloodLevel = true, repairs = true, cooked = true, burnt = true,
    activated = true,
}

local function copiedFactGroup(prefix, fields, required)
    local result = {}
    for _, field in ipairs(fields) do
        local value = itemFactsScratch[prefix .. field.key]
        if value == nil then
            if required == true or type(required) == "table" and required[field.key] then
                return nil, false
            end
        else
            if field.kind == "boolean" then
                if type(value) ~= "boolean" then return nil, false end
            elseif type(value) ~= "number" or finite(value, nil) == nil then
                return nil, false
            elseif field.kind == "integer" then
                value = math.floor(value)
            end
            result[field.key] = value
        end
    end
    return hasEntries(result) and result or nil, true
end

local function captureNativeItemFacts(item)
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    if bridge == nil then return nil end
    local tracing = SC.Performance and type(SC.Performance.isTracing) == "function"
        and SC.Performance.isTracing() == true
    local started = tracing and (type(getTimestampMs) == "function"
        and tonumber(getTimestampMs()) or 0) or nil
    local scope = tracing and SC.Performance.beginScope("persistence.item-native") or nil
    local called, mask = staticInvoke(bridge, "captureItemFacts", item, itemFactsScratch)
    if scope then
        SC.Performance.endScope(scope)
        SC.Performance.record("persistence.item-native", nil,
            math.max(0, (type(getTimestampMs) == "function"
                and tonumber(getTimestampMs()) or started) - started), 1, false)
    end
    mask = called and tonumber(mask) or nil
    if mask == nil or mask < 0 or mask > 31 or mask ~= math.floor(mask)
        or type(itemFactsScratch.type) ~= "string" or itemFactsScratch.type == ""
        or type(itemFactsScratch.condition) ~= "number"
        or finite(itemFactsScratch.condition, nil) == nil
        or type(itemFactsScratch.favorite) ~= "boolean" then return nil end
    local scalar, scalarValid = copiedFactGroup(
        "scalar_", scalarItemFields, requiredNativeScalarFields)
    if not scalarValid then return nil end
    local result = {
        type = text(itemFactsScratch.type, "", 128),
        condition = math.floor(itemFactsScratch.condition),
        favorite = itemFactsScratch.favorite == true,
        scalar = scalar,
    }
    if maskHas(mask, 2) then
        local group, valid = copiedFactGroup(
            "drainable_", drainableItemFields, { currentUses = true })
        if not valid then return nil end
        result.drainable = group
    end
    if maskHas(mask, 1) then
        if type(itemFactsScratch.scalar_frozen) ~= "boolean" then return nil end
        local group, valid = copiedFactGroup("food_", foodItemFields, true)
        if not valid then return nil end
        result.food = group
    end
    if maskHas(mask, 16) then
        if type(itemFactsScratch.key_id) ~= "number"
            or finite(itemFactsScratch.key_id, nil) == nil then return nil end
        result.key = { id = math.floor(itemFactsScratch.key_id) }
    end
    if maskHas(mask, 4) then
        if type(itemFactsScratch.firearm_currentAmmo) ~= "number"
            or finite(itemFactsScratch.firearm_currentAmmo, nil) == nil
            or type(itemFactsScratch.firearm_containsClip) ~= "boolean"
            or type(itemFactsScratch.firearm_roundChambered) ~= "boolean"
            or type(itemFactsScratch.firearm_jammed) ~= "boolean"
            or (itemFactsScratch.firearm_fireMode ~= nil
                and type(itemFactsScratch.firearm_fireMode) ~= "string") then return nil end
        result.firearm = {
            currentAmmo = math.max(0, math.floor(itemFactsScratch.firearm_currentAmmo)),
            containsClip = itemFactsScratch.firearm_containsClip,
            roundChambered = itemFactsScratch.firearm_roundChambered,
            jammed = itemFactsScratch.firearm_jammed,
            fireMode = itemFactsScratch.firearm_fireMode,
        }
    elseif maskHas(mask, 8) then
        if type(itemFactsScratch.magazine_currentAmmo) ~= "number"
            or finite(itemFactsScratch.magazine_currentAmmo, nil) == nil then return nil end
        result.magazine = {
            currentAmmo = math.max(0, math.floor(itemFactsScratch.magazine_currentAmmo)),
        }
    end
    return result
end

local function copyWriting(source)
    if source == nil then return nil end
    if type(source) ~= "table" or type(source.pages) ~= "table" or #source.pages > 256 then
        return nil, "invalid written page list"
    end
    local result, seen, bytes, count = { pages = {} }, {}, 0, 0
    for key, page in pairs(source.pages) do
        count = count + 1
        if type(key) ~= "number" or key < 1 or key > #source.pages or key % 1 ~= 0
            or type(page) ~= "table" or type(page.text) ~= "string" or #page.text > 16384 then
            return nil, "invalid written page"
        end
        local number = finite(page.number, nil)
        if not number or number < 1 or number > 65535 or number % 1 ~= 0 or seen[number] then
            return nil, "invalid or duplicate written page number"
        end
        bytes, seen[number] = bytes + #page.text, true
        if bytes > 262144 then return nil, "written pages exceed the persistence text limit" end
        result.pages[key] = { number = number, text = page.text }
    end
    if count ~= #source.pages then return nil, "sparse written page list" end
    if source.lockedBy ~= nil then
        if type(source.lockedBy) ~= "string" or #source.lockedBy > 256 then
            return nil, "invalid notebook owner"
        end
        result.lockedBy = source.lockedBy
    end
    return result
end

local function captureWriting(item)
    if method(item, "isEmptyPages") == nil then return nil end
    local emptyOk, empty = invoke(item, "isEmptyPages")
    if not emptyOk then return nil, "written page state is unavailable" end
    if empty == true then return nil end -- Avoid initializing blank native books.
    local pagesOk, pages = invoke(item, "getCustomPages")
    local sizeOk, count = invoke(pages, "size")
    count = sizeOk and finite(count, nil) or nil
    if not pagesOk or not count or count < 0 or count > 256 or count % 1 ~= 0 then
        return nil, "written page count is unavailable or exceeds the persistence limit"
    end
    if type(transformIntoKahluaTable) == "function" then
        -- Use the game's exposed HashMap converter; implementation-class
        -- iterators are not consistently exposed to Lua in Build 42.
        local converted, values = pcall(transformIntoKahluaTable, pages)
        if not converted or type(values) ~= "table" then return nil, "written page map is unavailable" end
        local source = { pages = {} }
        for number, content in pairs(values) do
            number = finite(number, nil) or tonumber(tostring(number))
            source.pages[#source.pages + 1] = { number = number, text = content }
        end
        if #source.pages ~= count then return nil, "written page map count changed" end
        local ownerOk, owner = invoke(item, "getLockedBy")
        if ownerOk and owner ~= nil then source.lockedBy = owner end
        return copyWriting(source)
    end
    local keysOk, keys = invoke(pages, "keySet")
    if keysOk and keys and method(keys, "get") == nil then
        keysOk, keys = pcall(function() return ArrayList.new(keys) end)
    end
    if not keysOk or not keys or listSize(keys) ~= count then
        return nil, "written page numbers are unavailable"
    end
    local source = { pages = {} }
    for index = 0, count - 1 do
        local number = finite(listGet(keys, index), nil)
        if not number or number < 1 or number > 65535 or number % 1 ~= 0 then
            return nil, "invalid native written page number"
        end
        local read, content = invoke(item, "seePage", number)
        if not read or type(content) ~= "string" then return nil, "written page text is unavailable" end
        source.pages[#source.pages + 1] = { number = number, text = content }
    end
    local ownerOk, owner = invoke(item, "getLockedBy")
    if ownerOk and owner ~= nil then source.lockedBy = owner end
    return copyWriting(source)
end

function itemTitles.read(item)
    if method(item, "getDisplayName") ~= nil then
        local ok, name = invoke(item, "getDisplayName")
        return ok, name, true
    end
    return invoke(item, "getName")
end

function itemTitles.restoredName(item, entry)
    if entry.customNameRaw or not entry.customNameFlag or not isItemClass(item, "Food") then
        return entry.customName
    end
    local legacyRaw = entry.modData and entry.modData.customName
    if type(legacyRaw) ~= "string" or legacyRaw == "" or legacyRaw == entry.customName then
        return entry.customName
    end
    -- Old saves captured the decorated Food.getName() value. Vanilla also
    -- saved the raw name when setting the custom-name flag. Accept that value
    -- only if the food's native renderer reproduces the original snapshot.
    local rawOk, raw = invoke(item, "getDisplayName")
    local renderedOk, rendered = invoke(item, "getName")
    if rawOk and type(raw) == "string" and raw ~= "" and renderedOk and type(rendered) == "string" then
        local first, last = string.find(rendered, raw, 1, true)
        if first and not string.find(rendered, raw, last + 1, true)
            and string.sub(rendered, 1, first - 1) .. legacyRaw .. string.sub(rendered, last + 1) == entry.customName then
            return legacyRaw
        end
    end
    return entry.customName
end

function itemTitles.matchDetachedName(item, expected, actual)
    if expected.customName ~= nil and not expected.customNameRaw and actual and actual.customNameRaw then
        expected.customName = itemTitles.restoredName(item, expected)
        expected.customNameRaw = true
    end
end

local function captureItemCore(item, context)
    local entry = captureNativeItemFacts(item)
    local ok, value
    if entry == nil then
        local typeOk, fullType = invoke(item, "getFullType")
        if not typeOk or fullType == nil then return nil end
        entry = { type = text(fullType, "", 128) }
        ok, value = invoke(item, "getCondition")
        if ok then entry.condition = math.floor(finite(value, 0)) end
        ok, value = invoke(item, "isFavorite")
        if ok then entry.favorite = value == true end
        -- Persist only properties the concrete item can also accept.
        entry.scalar = captureItemFields(item, scalarItemFields)
        if isItemClass(item, "DrainableComboItem") then
            entry.drainable = captureItemFields(item, drainableItemFields)
        end
        local keyOk, keyId = invoke(item, "getKeyId")
        if keyOk and method(item, "setKeyId") ~= nil and finite(keyId, nil) ~= nil
            and math.floor(finite(keyId, -1)) >= 0 then
            entry.key = { id = math.floor(finite(keyId, -1)) }
        end
        -- Calling every Food getter on ordinary InventoryItem was both noisy
        -- and expensive. Only a verified Food object owns this state.
        if isItemClass(item, "Food") then
            entry.food = captureItemFields(item, foodItemFields)
        end
    end
    local writing, writingReason = captureWriting(item)
    if writingReason then return nil, writingReason end
    entry.writing = writing
    local customOk, custom = invoke(item, "isCustomName")
    if writing or customOk and custom == true then
        local nameOk, name, raw = itemTitles.read(item)
        if not nameOk or type(name) ~= "string" or #name > 1024 then
            return nil, "custom item title is unavailable or exceeds the persistence limit"
        end
        entry.customName = name
        entry.customNameFlag = customOk and custom == true
        entry.customNameRaw = raw
    end
    local dataOk, modData = invoke(item, "getModData")
    if dataOk and type(modData) == "table" then
        -- Item modData is written by vanilla and other mods too, sometimes
        -- from Java: torn sheets keep their filterLife as a boxed Float. One
        -- such value must not abort every companion's save.
        local copied, copyReason = stableCopy(modData, 5,
            SC.Config.get("persistenceMaxItemModDataEntries"),
            "$.inventory[].modData", true)
        if copyReason ~= nil then return nil, copyReason end
        if hasEntries(copied) then entry.modData = copied end
    end
    local animalGetter = nativeAnimals.getters[entry.type]
    if animalGetter then
        local chunks, reason = nativeAnimals.capture(item, animalGetter, dataOk and modData or nil)
        if reason then return nil, reason end
        if chunks then
            local identified, nativeId = invoke(item, "getID")
            if not identified or not nativeAnimals.validId(nativeId) then
                return nil, "native animal item identity is unavailable"
            end
            -- The exact native payload owns condition, names, age, and all
            -- other intrinsic properties. Save only the Lua-side overlay.
            entry = { type = entry.type, favorite = entry.favorite, modData = entry.modData,
                nativeAnimal = chunks, nativeAnimalId = nativeId }
        end
    end
    if SC.PersonalItems and type(SC.PersonalItems.personalRecord) == "function" then
        local personal = SC.PersonalItems.personalRecord(item)
        if personal then
            local copied, copyReason = stableCopy(personal, 3, 48,
                "$.inventory[].personal")
            if copyReason ~= nil then return nil, copyReason end
            entry.personal = copied
        end
    end
    if entry.nativeAnimal then return nativeAnimals.captureExactId(item, entry, context) end
    local firearm = entry.firearm ~= nil
    if entry.firearm == nil and entry.magazine == nil and type(instanceof) == "function" then
        local instanceOk, instanceResult = pcall(instanceof, item, "HandWeapon")
        firearm = instanceOk and instanceResult == true
    end
    if firearm and entry.firearm == nil then
        entry.firearm = {}
        local fields = {
            currentAmmo = "getCurrentAmmoCount",
            containsClip = "isContainsClip",
            roundChambered = "isRoundChambered",
            jammed = "isJammed",
            fireMode = "getFireMode",
        }
        for key, getter in pairs(fields) do
            ok, value = invoke(item, getter)
            if ok and (type(value) == "number" or type(value) == "boolean" or type(value) == "string") then
                entry.firearm[key] = value
            end
        end
    elseif entry.magazine == nil and method(item, "getCurrentAmmoCount") ~= nil
        and method(item, "setCurrentAmmoCount") ~= nil then
        -- A spare magazine is an InventoryItem (not a HandWeapon) but still tracks
        -- its loaded rounds. Persist them via a verified getter/setter so a saved
        -- magazine keeps its ammunition and stays usable reload supply after load
        -- (hasReloadAmmo checks the current count), instead of rebuilding empty (LF-02).
        local ammoOk, ammoCount = invoke(item, "getCurrentAmmoCount")
        if ammoOk and type(ammoCount) == "number" then
            entry.magazine = { currentAmmo = math.max(0, math.floor(ammoCount)) }
        end
    end
    local fluid, fluidReason = captureFluid(item)
    if fluidReason then return nil, fluidReason end
    if fluid then entry.fluid = fluid end
    if isItemClass(item, "Radio") then
        local radio, radioReason = captureRadioState(item)
        if not radio then return nil, radioReason end
        entry.radio = radio
    end
    entry.visual = captureItemVisual(item)
    return nativeAnimals.captureExactId(item, entry, context)
end

local function captureItem(item, context)
    local performance = SC.Performance
    if not performance or type(performance.isTracing) ~= "function"
        or performance.isTracing() ~= true then return captureItemCore(item, context) end
    local started = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    local scope = performance.beginScope("persistence.item-capture")
    local values = SC.Call.pack(pcall(captureItemCore, item, context))
    performance.endScope(scope)
    local finished = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or started
    performance.record("persistence.item-capture", nil,
        math.max(0, finished - started), 1, false)
    if values[1] ~= true then error(values[2], 0) end
    return SC.Call.unpack(values, 2, values.n)
end

local function captureInventory(actor, captureContext)
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then
        return nil, "native inventory is unavailable"
    end
    local itemsOk, items = invoke(inventory, "getItems")
    if not itemsOk or items == nil then
        return nil, "native inventory item list is unavailable"
    end

    local context = {
        count = 0,
        maximum = SC.Config.get("persistenceMaxInventoryItems"),
        maxDepth = SC.Config.get("persistenceMaxInventoryDepth"),
        seen = {},
        itemIds = {},
        preserveNativeIds = captureContext and captureContext.preserveNativeIds == true,
        nativeIds = {},
    }
    local roots = {}
    local captureNode

    local function nextId(prefix)
        context.count = context.count + 1
        if context.count > context.maximum then
            return nil, "inventory exceeds the persistence item limit"
        end
        return tostring(prefix or "i") .. tostring(context.count)
    end

    captureNode = function(item, depth, prefix)
        if item == nil then return nil, "inventory contains a nil item" end
        if context.seen[item] then return nil, "inventory container cycle detected" end
        if depth > context.maxDepth then return nil, "inventory exceeds the persistence depth limit" end
        local id, idReason = nextId(prefix)
        if not id then return nil, idReason end
        context.seen[item] = true
        local entry, entryReason = captureItem(item, context)
        if not entry then return nil, entryReason or "inventory item has no stable type" end
        entry.id = id
        context.itemIds[item] = id

        local nestedOk, nested = invoke(item, "getInventory")
        local isContainerOk, isContainer = invoke(item, "IsInventoryContainer")
        if nestedOk and nested ~= nil then
            local childListOk, childList = invoke(nested, "getItems")
            if not childListOk or childList == nil then
                return nil, "nested inventory item list is unavailable for "
                    .. tostring(entry.type) .. ": " .. tostring(childList)
            end
            entry.children = {}
            for index = 0, listSize(childList) - 1 do
                local child, available = liveListItem(childList, index)
                if not available then return nil, "inventory changed during capture" end
                local captured, reason = captureNode(child, depth + 1, "i")
                if not captured then return nil, reason end
                entry.children[#entry.children + 1] = captured
            end
        elseif isContainerOk and isContainer == true then
            return nil, "inventory container has no nested inventory: "
                .. tostring(entry.type) .. ": " .. tostring(nested)
        end

        local partsOk, parts = invoke(item, "getAllWeaponParts")
        if partsOk and parts ~= nil and listSize(parts) > 0 then
            entry.weaponParts = {}
            for index = 0, listSize(parts) - 1 do
                local part, available = liveListItem(parts, index)
                if not available then return nil, "inventory changed during capture" end
                local partId, partIdReason = nextId("p")
                if not partId then return nil, partIdReason end
                local partEntry, partReason = captureItem(part, context)
                if not partEntry then return nil, partReason or "weapon part has no stable type" end
                partEntry.id = partId
                entry.weaponParts[#entry.weaponParts + 1] = partEntry
                captureYieldPoint()
            end
        end
        captureYieldPoint()
        return entry
    end

    local function ensureRoot(item)
        if item == nil then return nil end
        if context.itemIds[item] then return context.itemIds[item] end
        local entry, reason = captureNode(item, 1, "i")
        if not entry then return nil, reason end
        roots[#roots + 1] = entry
        return entry.id
    end

    for index = 0, listSize(items) - 1 do
        local item, available = liveListItem(items, index)
        if not available then return nil, "inventory changed during capture" end
        local _, reason = ensureRoot(item)
        if reason then return nil, reason end
    end

    local equipment = { worn = {}, attached = {} }
    local primaryOk, primary = invoke(actor, "getPrimaryHandItem")
    if primaryOk and primary ~= nil then
        local id, reason = ensureRoot(primary)
        if not id then return nil, reason or "primary hand item could not be captured" end
        equipment.primary = id
    end
    local secondaryOk, secondary = invoke(actor, "getSecondaryHandItem")
    if secondaryOk and secondary ~= nil then
        local id, reason = ensureRoot(secondary)
        if not id then return nil, reason or "secondary hand item could not be captured" end
        equipment.secondary = id
    end
    local wornOk, worn = invoke(actor, "getWornItems")
    if wornOk and worn ~= nil then
        for index = 0, math.min(listSize(worn), 128) - 1 do
            local wornEntry, available = liveListItem(worn, index)
            if not available then return nil, "inventory changed during capture" end
            local itemOk, item = invoke(wornEntry, "getItem")
            local locationOk, location = invoke(wornEntry, "getLocation")
            if itemOk and item ~= nil and locationOk and location ~= nil then
                local id, reason = ensureRoot(item)
                if not id then return nil, reason or "worn item could not be captured" end
                equipment.worn[#equipment.worn + 1] = {
                    location = text(location, "", 96), id = id,
                }
            end
        end
    end
    local shower = SC.HygieneClothing and SC.HygieneClothing.outfitForSave(actor)
        or SC.Downtime and type(SC.Downtime.showerOutfitForSave) == "function"
        and SC.Downtime.showerOutfitForSave(actor) or nil
    if shower then
        local slots, wornIds = {}, {}
        for _, row in ipairs(equipment.worn) do slots[row.location], wornIds[row.id] = true, true end
        for _, row in ipairs(shower.worn) do
            -- Only reference items already captured from this actor's actual
            -- inventory. A missing receipt item is never recreated or imported.
            local id, location = context.itemIds[row.item], text(row.location, "", 96)
            if id and not slots[location] and not wornIds[id] then
                equipment.worn[#equipment.worn+1] = {id=id,location=location}
                slots[location], wornIds[id] = true, true
            end
        end
        for _, side in ipairs({"primary", "secondary"}) do
            if equipment[side] == nil then equipment[side] = context.itemIds[shower[side]] end
        end
    end
    local workoutHands = SC.NativeWorkout and SC.NativeWorkout.handsForSave(actor)
    if workoutHands then
        equipment.primary = context.itemIds[workoutHands.primary]
        equipment.secondary = context.itemIds[workoutHands.secondary]
    end
    local attachedOk, attached = invoke(actor, "getAttachedItems")
    if attachedOk and attached ~= nil then
        for index = 0, math.min(listSize(attached), 64) - 1 do
            local attachedEntry, available = liveListItem(attached, index)
            if not available then return nil, "inventory changed during capture" end
            local itemOk, item = invoke(attachedEntry, "getItem")
            local locationOk, location = invoke(attachedEntry, "getLocation")
            if itemOk and item ~= nil and locationOk and location ~= nil then
                local radio = SC.RadioEndpoints
                local handset = radio and radio.isHandset and radio.isHandset(item)
                local metadata = handset and radio.attachment(actor,item) or nil
                local slotOk, slot = invoke(item, "getAttachedSlot")
                local containerOk, container = invoke(item, "getContainer")
                -- Lost slot providers and stale transfer references should
                -- leave the real radio in inventory, never recreate it.
                local staleRadio = handset and (not containerOk or container ~= inventory
                    or (slotOk and type(slot) == "number" and slot >= 1 and not metadata))
                if not staleRadio then
                    local id, reason = ensureRoot(item)
                    if not id then return nil, reason or "attached item could not be captured" end
                    equipment.attached[#equipment.attached + 1] = {
                        location = text(location, "", 96), id = id, radioHotbar = metadata,
                    }
                end
            end
        end
    end
    table.sort(equipment.worn, function(a, b)
        if a.location == b.location then return a.id < b.id end
        return a.location < b.location
    end)
    table.sort(equipment.attached, function(a, b)
        if a.location == b.location then return a.id < b.id end
        return a.location < b.location
    end)
    return {
        schema = 2,
        complete = true,
        count = context.count,
        roots = roots,
        equipment = equipment,
        preserveNativeIds = context.preserveNativeIds and true or nil,
    }
end

-- Trade recovery may temporarily own an item that is in neither actor
-- inventory. Capture it with the same state schema as ordinary inventories so
-- a save during recovery never degrades to an unpersisted native reference.
function persistence.captureDetachedItem(item, options)
    if item == nil then return nil, "detached inventory item is required" end
    local exact = type(options) == "table" and options.preserveNativeIds == true
    local context = exact and { preserveNativeIds = true, nativeIds = {} } or nil
    local entry, reason = captureItem(item, context)
    if entry == nil then return nil, reason or "detached item has no stable type" end
    -- Item names on receipts can be longer than the inventory format allows.
    -- A shortened type could restore another item after a failed transfer.
    local typed, kind = invoke(item, "getFullType")
    if not typed or entry.type ~= kind then return nil, "detached item type cannot be preserved" end
    entry.id, entry.children, entry.weaponParts = "recovery-item", {}, {}
    local count = 1
    local nestedOk, nested = invoke(item, "getInventory")
    if nestedOk and nested ~= nil then
        local itemsOk, items = invoke(nested, "getItems")
        if not itemsOk or items == nil then
            return nil, "detached container contents are unavailable"
        end
        if listSize(items) > 0 then
            return nil, "detached trade container must remain empty"
        end
    end
    local partsOk, parts = invoke(item, "getAllWeaponParts")
    if partsOk and parts ~= nil then
        for index = 0, listSize(parts) - 1 do
            local part = listGet(parts, index)
            local partEntry, partReason = captureItem(part, context)
            if partEntry == nil then
                return nil, partReason or "detached weapon part has no stable type"
            end
            local known, partType = invoke(part, "getFullType")
            if not known or partEntry.type ~= partType then return nil, "detached weapon part type cannot be preserved" end
            count = count + 1
            partEntry.id, partEntry.children, partEntry.weaponParts =
                "recovery-part-" .. tostring(count - 1), {}, {}
            entry.weaponParts[#entry.weaponParts + 1] = partEntry
        end
    end
    return {
        schema = 2, complete = true, count = count, roots = { entry },
        equipment = { worn = {}, attached = {} },
        preserveNativeIds = exact and true or nil,
    }
end

local function capturePossessions(actor, source, ownerId, context)
    local possessions, copyReason = stableCopy(source or {}, 6, 256, "$.possessions")
    if copyReason ~= nil then return nil, copyReason end
    possessions.version = 1
    local keepsake = type(possessions.keepsake) == "table" and possessions.keepsake or nil
    if not keepsake or type(keepsake.key) ~= "string" or keepsake.key == "" then return possessions end
    local item, depth
    if SC.PersonalItems and type(SC.PersonalItems.find) == "function" then
        item, depth = SC.PersonalItems.find(actor, keepsake.key)
    end
    if item then
        keepsake.status = "carried"
        keepsake.lastSeenAt = math.max(0, finite(keepsake.lastSeenAt, 0))
        if depth and depth > 0 then
            local nested, nestedReason = captureItem(item, context)
            if nested == nil then return nil, nestedReason end
            keepsake.nestedCarried = nested
        else keepsake.nestedCarried = nil end
    else
        keepsake.status = "not_carried"
        keepsake.nestedCarried = nil
    end
    keepsake.ownerId = text(keepsake.ownerId, ownerId, 80)
    possessions.keepsake = keepsake
    return possessions
end

-- A skill book's XP multiplier and the level range it applies to. Optional
-- on each saved skill entry; saves written before 0.27.108 have none.
local function normalizeSkillMultiplier(value)
    if type(value) ~= "table" or type(value.value) ~= "number"
        or type(value.minLevel) ~= "number" or type(value.maxLevel) ~= "number" then
        return nil
    end
    local multiplier = finite(value.value, nil)
    local minimum, maximum = finite(value.minLevel, nil), finite(value.maxLevel, nil)
    if multiplier == nil or multiplier <= 0 or multiplier > 1000
        or minimum == nil or maximum == nil
        or minimum ~= math.floor(minimum) or maximum ~= math.floor(maximum)
        or minimum < 0 or maximum > 10 or minimum > maximum then
        return nil
    end
    return { value = multiplier, minLevel = minimum, maxLevel = maximum }
end

-- The game keeps skill-book progress only in the native XP, which companions
-- don't save, and Lua cannot read its level range, so the bridge reports it.
local function captureSkillMultipliers(actor, result)
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    if bridge == nil then return end
    local facts = {}
    local called, count = staticInvoke(bridge, "readSkillMultipliers", actor, facts)
    count = called and tonumber(count) or nil
    if count == nil or count < 1 or count ~= math.floor(count) then return end
    local byId = {}
    for _, entry in ipairs(result) do byId[entry.id] = entry end
    local perks = type(_G) == "table" and rawget(_G, "Perks") or nil
    for group = 0, math.min(count, 128) - 1 do
        local id = facts[group * 4 + 1]
        local multiplier = normalizeSkillMultiplier({
            value = facts[group * 4 + 2],
            minLevel = facts[group * 4 + 3],
            maxLevel = facts[group * 4 + 4],
        })
        id = type(id) == "string" and text(id, "", 96) or ""
        local entry = byId[id]
        if entry == nil and id ~= "" and multiplier ~= nil and #result < 128 and perks ~= nil then
            -- A book read before its first XP: the skill has no entry yet.
            local perkOk, perk = staticInvoke(perks, "FromString", id)
            local idOk, resolvedId = invoke(perk, "getId")
            local _, sentinelMax = fieldValue(perks, "MAX")
            local _, sentinelNone = fieldValue(perks, "None")
            local levelOk, level = false, nil
            if perkOk and perk ~= nil and perk ~= sentinelMax and perk ~= sentinelNone then
                levelOk, level = invoke(actor, "getPerkLevel", perk)
            end
            level = levelOk and finite(level, nil) or nil
            if idOk and resolvedId == id and level ~= nil then
                entry = { id = id, level = math.max(0, math.floor(level)) }
                result[#result + 1], byId[id] = entry, entry
            end
        end
        if entry ~= nil and multiplier ~= nil then entry.multiplier = multiplier end
    end
end

local function captureSkills(actor)
    local result, seen = {}, {}
    local listOk, list = invoke(actor, "getPerkList")
    local xpOk, xp = invoke(actor, "getXp")
    if not listOk or list == nil then
        return result
    end
    local function append(perk, positiveOnly)
        if perk == nil or #result >= 128 then return end
        local idOk, id = invoke(perk, "getId")
        if not idOk or id == nil then return end
        id = text(id, "", 96)
        if id == "" or seen[id] then return end
        local valueOk, value = false, nil
        if xpOk then valueOk, value = invoke(xp, "getXP", perk) end
        value = valueOk and finite(value, nil) or nil
        if positiveOnly and (value == nil or value <= 0) then return end
        local levelOk, level = invoke(actor, "getPerkLevel", perk)
        local entry = {id=id,level=levelOk and math.max(0, math.floor(finite(level, 0))) or 0}
        if value ~= nil then entry.xp = math.max(0, value) end
        result[#result + 1], seen[id] = entry, true
    end
    for index = 0, math.min(listSize(list), 128) - 1 do
        local info = listGet(list, index)
        append(info and info.perk, false)
    end
    -- Native XP can exist before the first level creates a PerkInfo. Read the
    -- public registry as the stock skills panel does; retain only positive XP
    -- omitted by the actor's list, within the existing shared 128-skill bound.
    local factory = type(_G) == "table" and rawget(_G, "PerkFactory") or nil
    local registryOk, registry = fieldValue(factory, "PerkList")
    if xpOk and registryOk and registry ~= nil then
        for index = 0, math.min(listSize(registry), 128) - 1 do
            if #result >= 128 then break end
            append(listGet(registry, index), true)
        end
    end
    captureSkillMultipliers(actor, result)
    return result
end

local function normalizeFitnessSnapshot(value)
    return type(value) == "string" and #value <= 4096
        and string.match(value, "^LF1:%d+:[A-Za-z0-9+/=]+$") and value or nil
end

local function captureFitness(actor)
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    local called, value = staticInvoke(bridge, "captureCompanionFitness", actor)
    return called and normalizeFitnessSnapshot(value) or nil
end

local function restoreFitness(actor, value)
    if value == nil then return end
    -- Every restore path checks the format; the bridge decodes it again.
    if not normalizeFitnessSnapshot(value) then
        if SC.Diagnostics then
            SC.Diagnostics.report("fitness", SC.Registry.idOf(actor), "malformed native fitness snapshot ignored")
        end
        return
    end
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    local called, restored = staticInvoke(bridge, "restoreCompanionFitness", actor, value)
    if (not called or restored ~= true) and SC.Diagnostics then
        SC.Diagnostics.report("fitness", SC.Registry.idOf(actor), "optional native fitness snapshot could not be restored")
    end
end

-- Skill books keep progress by reader and full item type. The held copy is
-- transferable, so its native item pages cannot be used as a save receipt.
function persistence.copyReadingPages(source)
    if type(source) ~= "table" then return nil end
    local result, count = {}, 0
    for fullType, pages in pairs(source) do
        if type(fullType) == "string" and #fullType > 2 and #fullType <= 128
            and fullType:find(".", 1, true) and not fullType:find("%c")
            and type(pages) == "number" and pages >= 1 and pages <= 1000000
            and pages == math.floor(pages) then
            count = count + 1
            if count > 512 then return nil end
            result[fullType] = pages
        end
    end
    return count > 0 and result or nil
end

function persistence.applyReadingPages(actor, pages)
    if not pages then return true end
    local readable, data = invoke(actor, "getModData")
    if not readable or type(data) ~= "table" then return false, "reading ledger is unavailable" end
    local restored = {}
    for fullType, saved in pairs(pages) do
        local checked, current = invoke(actor, "getAlreadyReadPages", fullType)
        if not checked or type(current) ~= "number" or current < 0 or current > 1000000
            or current ~= math.floor(current) then return false, "native reading progress is unavailable" end
        if current < saved then
            local written = invoke(actor, "setAlreadyReadPages", fullType, saved)
            checked, current = invoke(actor, "getAlreadyReadPages", fullType)
            if not written or not checked or current ~= saved then
                return false, "native reading progress could not be restored"
            end
        end
        restored[fullType] = current
    end
    data.SC_ReadingPages = restored
    return true
end

function persistence.captureKnownRecipes(actor)
    local ok, list = invoke(actor, "getKnownRecipes")
    if not ok then return nil end
    local result, seen = {}, {}
    for index = 0, math.min(listSize(list), 2048) - 1 do
        local name = listGet(list, index)
        if type(name) == "string" and #name > 0 and #name <= 192
            and not name:find("%c") and not seen[name] then
            result[#result + 1], seen[name] = name, true
        end
    end
    return #result > 0 and result or nil
end

function persistence.applyKnownRecipes(actor, knownRecipes)
    if not knownRecipes or #knownRecipes == 0 then return true end
    local readable, list = invoke(actor, "getKnownRecipes")
    if not readable or not list then return false, "native recipe knowledge is unavailable" end
    for _, name in ipairs(knownRecipes or {}) do
        -- Stock reading writes this native list. Replay exact entries even
        -- if a trait or mod already makes the recipe usable indirectly.
        local checked, known = invoke(list, "contains", name)
        if checked and known ~= true then
            local called, accepted = invoke(list, "add", name)
            if called and accepted ~= false then
                checked, known = invoke(list, "contains", name)
            end
        end
        if not checked or known ~= true then
            return false, "native recipe knowledge could not be restored"
        end
    end
    return true
end

-- Canonical bounded schema for the latest-downtime record (R2-06). The command
-- layer stores a structured fact {kind, label, labelKey, detail, at}; capturing it as text()
-- turned the table into an opaque "table: ..." address. Preserve the structured
-- fields, keep a legacy plain string, and drop anything else.
local function captureLastDowntime(value)
    if type(value) == "string" then
        return value ~= "" and text(value, "", 64) or nil
    end
    if type(value) ~= "table" then return nil end
    local at = tonumber(value.at)
    local addon = SC.StableValue.isAddonKind(value.kind)
    local downtimeRecord = {
        kind = type(value.kind) == "string" and text(value.kind, "", addon and 96 or 32) or nil,
        label = type(value.label) == "string" and text(value.label, "", addon and 48 or 64) or nil,
        labelKey = addon and type(value.labelKey) == "string"
            and SC.StableValue.addonTextKey({ translate = value.labelKey }) or nil,
        detail = type(value.detail) == "string" and text(value.detail, "", 64) or nil,
        at = at ~= nil and finite(at, nil) or nil,
    }
    if downtimeRecord.kind == nil and downtimeRecord.label == nil and downtimeRecord.labelKey == nil
        and downtimeRecord.detail == nil and downtimeRecord.at == nil then
        return nil
    end
    return downtimeRecord
end

function persistence.copyAdjustmentLedger(source)
    if type(source) ~= "table" then return nil end
    local result = {}
    if source.stress == true then result.stress = true end
    if type(source.exactPassive) == "table" then
        local strength = source.exactPassive.Strength == true
        local fitness = source.exactPassive.Fitness == true
        if strength or fitness then
            result.exactPassive = { Strength = strength or nil, Fitness = fitness or nil }
        end
    end
    if type(source.skillDays) == "table" then
        local days, count = {}, 0
        for skill, day in pairs(source.skillDays) do
            if count >= 128 then break end
            if type(skill) == "string" and #skill > 0 and #skill <= 96 and type(day) == "number"
                and finite(day, nil) ~= nil and day >= 0 and day == math.floor(day) then
                days[skill], count = day, count + 1
            end
        end
        if count > 0 then result.skillDays = days end
    end
    -- Add-on trust and bond spent on one game day, in measured size (0-10).
    -- A damaged amount counts as the whole day spent, never as a fresh budget.
    local day = source.relationshipDay
    if type(day) == "number" and finite(day, nil) ~= nil and day >= 0 and day == math.floor(day) then
        local function used(value)
            if value == nil then return 0 end
            return type(value) == "number" and finite(value, nil) ~= nil and value >= 0 and value <= 10 and value or 10
        end
        local trust, bond = used(source.trustUsed), used(source.bondUsed)
        if trust > 0 or bond > 0 then
            result.relationshipDay, result.trustUsed, result.bondUsed = day, trust, bond
        end
    end
    if result.stress or result.exactPassive or result.skillDays or result.relationshipDay then return result end
end

function persistence.isPersistentRecord(record)
    return record.recruited == true or type(record.factionId) == "string" or record.householdRefugee == true
        or (SC.CompanionLife and SC.CompanionLife.ownsDeparture(record)) == true
        or (SC.BanditCaptivity and SC.BanditCaptivity.isPrisoner(record.formerBandit)) == true
        or (SC.PeopleStrangers and SC.PeopleStrangers.is(record)) == true
end

function persistence.recordSaveBucket(record)
    return record.recruited ~= true and type(record.factionId) == "string"
        and "factionActors" or "companions"
end

local function savedOrderText(kind, fallback)
    if SC.StableValue.isAddonKind(kind) then return kind end
    return text(kind, fallback, 32)
end

-- An optional side marker refers to an existing native fracture. No mobility
-- state, pose, carrier, temporary command token or second wound is serialized.
function rescueData.valid(saved, capturing)
    local side = saved.rescueLeg
    if side == nil then return true end
    if (side ~= "left" and side ~= "right") or saved.merchantId ~= nil
        or saved.vehicle ~= nil or not rescueData.point(saved.position) or type(saved.order) ~= "table" then
        return false
    end
    if saved.recruited == true then
        if saved.factionId ~= nil or saved.order.current == "faction_duty" then return false end
    else
        -- Group import follows record validation. Check shape here, then require
        -- the exact treated resident from that import before any actor spawns.
        local order, point = saved.order, saved.position
        if saved.recruited ~= false or side ~= "left" or type(saved.factionId) ~= "string"
            or #saved.factionId < 1 or #saved.factionId > 96
            or saved.factionRole ~= "leader" or saved.factionLeader ~= true
            or saved.folk ~= nil or saved.folkFacts ~= nil or saved.formerBandit ~= nil
            or saved.source ~= nil or saved.key ~= nil or saved.personStayUntil ~= nil
            or saved.householdRefugee or saved.standoff or saved.escort or saved.sendAway or saved.turning
            or order.current ~= "faction_duty" or order.addonIntent or order.workTarget
            or order.followCarSqlId or order.returnOrder then return false end
        if not capturing and (type(order.anchor) ~= "table" or order.anchor.x ~= point.x
            or order.anchor.y ~= point.y or order.anchor.z ~= point.z) then return false end
    end
    local parts = type(saved.vitals) == "table" and saved.vitals.parts
    if not SC.StableValue.denseArray(parts, "vitals.parts", nil, 32, 1) then return false end
    local name = side == "right" and "LowerLeg_R" or "LowerLeg_L"
    local found = false
    for index, part in ipairs(parts) do
        if index > 32 or type(part) ~= "table" then return false end
        if part.type == name then
            if found or type(part.fractureTime) ~= "number" or finite(part.fractureTime, nil) == nil then
                return false
            end
            found = true
        end
    end
    return found
end

function rescueData.belongs(saved, group, waking)
    if type(group) ~= "table" or not SC.FolkRescue or not SC.FolkRescue.saved(group, saved) then return false end
    -- A resident with an embedded snapshot already has one recovery owner.
    -- Only the faction wake path can consume it, never a factionActors row.
    local member = group.members[1]
    if waking then return member.hibernated and member.snapshot == saved end
    return not member.hibernated and not member.snapshot
end

function rescueData.owned(saved, waking)
    local group = SC.Factions and SC.Factions.group and SC.Factions.group(saved.factionId)
    return rescueData.belongs(saved, group, waking) and SC.FolkRescue.seeded(group)
end

function rescueData.inDocument(saved, document)
    local factions = document and document.factions
    local groups = type(factions) == "table" and factions.groups
    local group = type(groups) == "table" and groups[saved.factionId]
    if not rescueData.belongs(saved, group) then return false end
    local stories = document.oddballs
    local key = group.oddball.id
    local seed = type(stories) == "table" and type(stories.seeded) == "table" and stories.seeded[key]
    return type(seed) == "table" and seed.groupId == group.id
        and type(stories.retired) == "table" and not stories.retired[key]
end

function rescueData.post(saved)
    if saved.rescueLeg ~= nil then
        local order = saved.order
        order.current = saved.recruited and "stay" or "faction_duty"
        order.anchor = copiedPosition(saved.position)
        order.addonIntent, order.guardSide, order.followCarSqlId = nil, nil, nil
        order.workTarget, order.returnOrder, order.returnWorkMode = nil, nil, nil
    end
    return saved
end

function persistence.captureRecord(record, vehicleState, options)
    if type(record) ~= "table" or not SC.Registry.isValidId(record.id) then
        return nil, "valid registry record is required"
    end
    local actor = record.actor
    if actor == nil then
        return nil, "active actor is required"
    end
    if SC.Downtime and type(SC.Downtime.prepareForSave) == "function" then
        local ready, reason = SC.Downtime.prepareForSave(actor)
        if ready ~= true then return nil, reason or "shower_not_restored" end
    end
    if type(record.runtime) == "table" and record.runtime.inactive == true then
        return nil, "inactive/unrecoverable actor cannot be captured"
    end
    if type(record.runtime) == "table" and record.runtime.adjustmentPending then
        return nil, "native adjustment is unsettled"
    end
    local merchantId = type(options) == "table" and options.merchantId or nil
    local merchant = false
    if merchantId and SC.TraderVisits and SC.TraderVisits.isActor(actor) then
        local known, data = invoke(actor, "getModData")
        merchant = known and type(data) == "table" and data.LF_TraderId == merchantId
    end
    local deadOk, dead = invoke(actor, "isDead")
    if not deadOk or dead == true or (merchantId and not merchant)
        or (not merchant and not persistence.isPersistentRecord(record)) then
        return nil, "actor is not a persistent living survivor"
    end
    local position = capturePosition(record, actor, options)
    if position == nil or position.x == nil or position.y == nil then
        return nil, "actor has no stable position"
    end
    local state = type(record.state) == "table" and record.state or {}
    local order = type(state.order) == "table" and state.order or {}
    local personality = type(state.personality) == "table" and state.personality or {}
    local objectives = type(state.objectives) == "table" and state.objectives or {}
    local context = { preserveNativeIds = type(options) == "table" and options.preserveNativeIds == true }
    if type(record.runtime)=="table" and record.runtime.pickupNativeIds==true then
        context.preserveNativeIds,context.pickupNativeIds=true,true
    end
    if SC.PickupService and type(SC.PickupService.ownsInventory)=="function"
        and SC.PickupService.ownsInventory(record.id) then context.preserveNativeIds,context.pickupNativeIds=true,true end
    local expedition = SC.Expedition
    if not context.preserveNativeIds and expedition and type(expedition.pendingHomeInventory) == "function" then
        local called, owned = pcall(expedition.pendingHomeInventory, record.id)
        if not called or type(owned) ~= "boolean" then return nil,"Home delivery inventory ownership is unavailable" end
        context.preserveNativeIds = owned
    end
    if not context.preserveNativeIds and expedition and type(expedition.pendingFuelInventory) == "function" then
        local called, owned = pcall(expedition.pendingFuelInventory, record.id)
        if not called or type(owned) ~= "boolean" then return nil,"Fuel delivery inventory ownership is unavailable" end
        context.preserveNativeIds = owned
    end
    local farm=SC.FarmWork
    if not context.preserveNativeIds and farm and type(farm.pendingMilkInventory)=="function" then
        local called,owned=pcall(farm.pendingMilkInventory,record.id)
        if not called or type(owned)~="boolean" then return nil,"Milk delivery inventory ownership is unavailable" end
        context.preserveNativeIds=owned
    end
    local sort = SC.SortBatch
    if not context.preserveNativeIds and sort and type(sort.pendingInventory) == "function" then
        local called, owned = pcall(sort.pendingInventory, record.id)
        if not called or type(owned) ~= "boolean" then return nil, "Sort inventory ownership is unavailable" end
        context.preserveNativeIds = owned
    elseif not context.preserveNativeIds and SC.CampJobs
        and type(SC.CampJobs.stockBatchInventoryPending) == "function" then
        context.preserveNativeIds = SC.CampJobs.stockBatchInventoryPending(record.id)
    end
    local possessions, possessionsReason = capturePossessions(actor, state.possessions, record.id, context)
    if possessions == nil then return nil, possessionsReason end
    local downtime = type(state.downtime) == "table" and state.downtime or {}
    local personSource, personKey
    if record.source ~= nil or record.key ~= nil then
        personSource, personKey = SC.Registry.savedProvenance(record.source, record.key)
    end
    local adjustmentLedger = persistence.copyAdjustmentLedger(record.addonAdjustments)
    local vitals, vitalsReason = SC.Vitals.capture(actor,
        personSource ~= nil or adjustmentLedger ~= nil and adjustmentLedger.stress == true)
    if vitals == nil then
        return nil, vitalsReason
    end
    if SC.NativeWorkout and SC.NativeWorkout.pendingLoan(actor) then context.preserveNativeIds = true end
    local inventorySnapshot, inventoryReason = captureInventory(actor, context)
    if inventorySnapshot == nil then return nil, inventoryReason end
    local archivedAnimals = type(record.runtime) == "table" and record.runtime.quarantinedAnimals
        or nativeAnimals.quarantineByActor[actor]
    if archivedAnimals then inventorySnapshot.quarantinedAnimals = archivedAnimals end
    local workTarget
    if type(order.workTarget) == "table" and finite(order.workTarget.x, nil) ~= nil
        and finite(order.workTarget.y, nil) ~= nil
        and finite(order.workTarget.objectIndex, nil) ~= nil then
        workTarget = {
            x = finite(order.workTarget.x, 0),
            y = finite(order.workTarget.y, 0),
            z = finite(order.workTarget.z, 0),
            objectIndex = math.floor(finite(order.workTarget.objectIndex, -1)),
            objectId = type(order.workTarget.objectId) == "string"
                and string.sub(order.workTarget.objectId, 1, 7) == "object:"
                and text(order.workTarget.objectId, "", 96) or nil,
            objectSignature = type(order.workTarget.objectSignature) == "string"
                and text(order.workTarget.objectSignature, "", 192) or nil,
            initialPlanks = math.max(0,
                math.floor(finite(order.workTarget.initialPlanks, 0))),
            baseJobId = type(order.workTarget.baseJobId) == "string"
                and text(order.workTarget.baseJobId, "", 64) or nil,
            barricadeSide = order.workTarget.barricadeSide == "same" and "same"
                or order.workTarget.barricadeSide == "opposite" and "opposite" or nil,
            kind = targetedWorkKinds[order.workTarget.kind]
                and order.workTarget.kind or "barricade",
            forceEntry = SC.ForceEntryState.copy(order.workTarget.forceEntry),
        }
    end
    -- The guard/stay post lives in the actor's SC_Anchor* mod-data (kept current by
    -- the command writeStable), separate from the actor's current world position.
    -- Persist it as order.anchor so a reloaded guard returns to its post rather than
    -- to wherever it happened to be standing when saved (R2-03).
    local orderAnchor
    local productionAction
    local anchorDataOk, anchorData = invoke(actor, "getModData")
    local commandSerial = finite(anchorDataOk and type(anchorData) == "table"
        and anchorData.SC_CommandSerial or order.commandSerial,0)
    if commandSerial ~= math.floor(commandSerial) or commandSerial < 0 or commandSerial > 10000000 then
        return nil,"invalid command serial during capture"
    end
    if anchorDataOk and type(anchorData) == "table"
        and finite(anchorData.SC_AnchorX, nil) ~= nil
        and finite(anchorData.SC_AnchorY, nil) ~= nil then
        orderAnchor = {
            x = finite(anchorData.SC_AnchorX, 0),
            y = finite(anchorData.SC_AnchorY, 0),
            z = finite(anchorData.SC_AnchorZ, 0),
        }
    end
    local rawProductionAction = anchorDataOk and type(anchorData) == "table"
        and anchorData.LF_ProductionSawReceipt or nil
    if type(rawProductionAction) == "table"
        and type(rawProductionAction.orderId) == "string"
        and string.sub(rawProductionAction.orderId, 1, 17) == "production-order:"
        and finite(rawProductionAction.beforeCount, nil) ~= nil then
        productionAction = {
            kind = "saw_logs",
            orderId = text(rawProductionAction.orderId, "", 96),
            logKey = type(rawProductionAction.logKey) == "string"
                and text(rawProductionAction.logKey, "", 128) or nil,
            beforeCount = math.max(0, math.min(256,
                math.floor(finite(rawProductionAction.beforeCount, 0)))),
            beforeIds = type(rawProductionAction.beforeIds) == "string"
                and #rawProductionAction.beforeIds <= 32768
                and rawProductionAction.beforeIds or nil,
            startedAt = math.max(0, finite(rawProductionAction.startedAt, 0)),
        }
    end
    local profile, copyReason = stableCopy(personality.profile, 3, 64,
        "$.personality.profile")
    if copyReason ~= nil then return nil, copyReason end
    local memories
    local maxMemories = SC.Config.get("maxMemories")
    local memoryLimit, ordinary = maxMemories, 0
    if type(personality.memories) == "table" then
        for _, memory in pairs(personality.memories) do
            if type(memory) == "table" and memory.kind == "addon_story" then
                memoryLimit = SC.Config.get("storyMemoryEntryLimit")
            else
                ordinary = ordinary + 1
            end
        end
    end
    if memoryLimit > maxMemories and ordinary > maxMemories then
        return nil, "$.personality.memories exceeds the configured maximum for ordinary memories"
    end
    memories, copyReason = copyList(personality.memories, memoryLimit, "$.personality.memories")
    if copyReason ~= nil then return nil, copyReason end
    local background
    background, copyReason = stableCopy(personality.background, 4, 128,
        "$.personality.background")
    if copyReason ~= nil then return nil, copyReason end
    local care
    care, copyReason = stableCopy(personality.care, 4, 512, "$.personality.care")
    if copyReason ~= nil then return nil, copyReason end
    local reveals
    reveals, copyReason = stableCopy(personality.reveals, 4, 128,
        "$.personality.reveals")
    if copyReason ~= nil then return nil, copyReason end
    local ritual
    ritual, copyReason = stableCopy(personality.ritual, 5, 96,
        "$.personality.ritual")
    if copyReason ~= nil then return nil, copyReason end
    local tales
    tales, copyReason = stableCopy(personality.tales, 5, 256,
        "$.personality.tales")
    if copyReason ~= nil then return nil, copyReason end
    local flavor
    flavor, copyReason = stableCopy(personality.flavor, 3, 128,
        "$.personality.flavor")
    if copyReason ~= nil then return nil, copyReason end
    local objectiveCopy
    objectiveCopy, copyReason = stableCopy(objectives, 6, 512, "$.objectives")
    if copyReason ~= nil then return nil, copyReason end
    local downtimeFacts
    downtimeFacts, copyReason = copyList(downtime.facts,
        SC.Config.get("maxDowntimeFacts"), "$.downtime.facts")
    if copyReason ~= nil then return nil, copyReason end
    local vehicleCopy
    vehicleCopy, copyReason = stableCopy(vehicleState, 4, 96, "$.vehicle")
    if copyReason ~= nil then return nil, copyReason end

    local saved = {
        rescueLeg = record.rescueLeg,
        patientBed = SC.Rescue and SC.Rescue.currentBed and SC.Rescue.currentBed(record)
            and SC.Rescue.savedBed(record) or nil,
        patientCare = SC.PatientCare and SC.PatientCare.copy(record) or nil,
        pickupNativeIds = context.pickupNativeIds == true or nil,
        restorePrimaryOnly = vehicleCopy == nil and type(record.runtime) == "table"
            and record.runtime.restorePrimaryOnly == true or nil,
        lootReturnPending = anchorDataOk and type(anchorData) == "table"
            and anchorData.LF_LootReturnPending == true or nil,
        lootReturnRetryAt = anchorDataOk and type(anchorData) == "table"
            and anchorData.LF_LootReturnPending == true
            and finite(anchorData.LF_LootReturnRetryAt, nil) or nil,
        id = record.id,
        recruited = record.recruited == true,
        source = personSource,
        addonAdjustments = adjustmentLedger,
        key = personKey,
        personStayUntil = personSource and record.personStayUntil or nil,
        personPost = personSource and record.personPost and SC.StableValue.copyMovePost(record.personPost) or nil,
        personRecruitGuarded = personSource and record.personRecruitGuarded or nil,
        personLeaving = personSource and record.personLeaving or nil,
        personGreeting = personSource and record.personGreeting or nil,
        personRefusal = personSource and record.personRefusal or nil,
        addonBody = personSource and SC.AddonBody and SC.AddonBody.savedData(record) or nil,
        bodyVisuals = SC.PeopleSetup and SC.PeopleSetup.captureBodyVisuals(actor) or nil,
        sendAway = SC.CompanionLife and SC.CompanionLife.departureData(record) or nil,
        turning = SC.CompanionLife and SC.CompanionLife.turnedData(record) or nil,
        escort = SC.PeopleEscort and SC.PeopleEscort.savedData(record) or nil,
        standoff = SC.AddonStandoff and SC.AddonStandoff.savedData(record) or nil,
        merchantId = merchant and merchantId or nil,
        folk = SC.FolkIdentity and SC.FolkIdentity.savedId(state.folk) or nil,
        folkFacts = SC.FolkIdentity and SC.FolkIdentity.savedFacts(state.folk, state.folkFacts) or nil,
        formerBandit = SC.BanditCaptivity and SC.BanditCaptivity.savedFacts(record.formerBandit) or nil,
        householdRefugee = record.householdRefugee == true and true or nil,
        refugeeLeaveHour = record.householdRefugee == true and finite(record.refugeeLeaveHour, nil) or nil,
        factionId = type(record.factionId) == "string" and text(record.factionId, "", 96) or nil,
        factionRole = type(record.factionRole) == "string" and text(record.factionRole, "", 32) or nil,
        factionLeader = record.factionLeader == true,
        identity = captureIdentity(record, actor),
        nickname = SC.Names and type(SC.Names.normalizeRecord) == "function"
            and SC.Names.normalizeRecord(record.nickname) or nil,
        nicknameMeta = SC.Names and type(SC.Names.normalizeMeta) == "function"
            and SC.Names.normalizeMeta(record.nicknameMeta) or nil,
        speechColorKey = SC.SpeechColors.assign(record),
        position = position,
        order = {
            current = savedOrderText(order.current, SC.Config.get("defaultOrder")),
            commandSerial = commandSerial,
            addonIntent = order.addonIntent and SC.OrderRegistry and SC.OrderRegistry.copyAddonIntent
                and SC.OrderRegistry.copyAddonIntent(order.current, order.addonIntent, commandSerial) or nil,
            followDistance = finite(order.followDistance, SC.Config.get("defaultFollowDistance")),
            anchor = orderAnchor,
            guardSide = SC.GuardPost and SC.GuardPost.copySide(order.guardSide) or nil,
            scavenge = order.scavenge ~= false,
            allowOverload = order.allowOverload == true,
            rideWithPlayer = order.rideWithPlayer ~= false,
            followCarSqlId = finite(order.followCarSqlId, nil),
            movementMode = text(order.movementMode,
                record.recruited == true and "copy" or "walk", 16),
            movementModeVersion = math.max(0,
                math.floor(finite(order.movementModeVersion, 0))),
            combatStance = text(order.combatStance, SC.Config.get("defaultCombatStance"), 32),
            combatDoctrine = text(order.combatDoctrine,
                SC.Config.get("defaultCombatDoctrine"), 32),
            holdFire = order.holdFire == true,
            weaponPriority = text(order.weaponPriority, SC.Config.get("defaultWeaponPriority"), 48),
            manualWeaponSerial = math.max(0, math.floor(finite(anchorDataOk
                and type(anchorData) == "table" and anchorData.SC_ManualWeaponSerial, 0))),
            workMode = text(order.workMode, "auto", 16),
            workTarget = workTarget,
            returnOrder = order.returnOrder ~= nil and savedOrderText(order.returnOrder, "stay") or nil,
            returnWorkMode = order.returnWorkMode ~= nil
                and text(order.returnWorkMode, "auto", 16) or nil,
        },
        group = state.group ~= nil and text(state.group, "", 64) or nil,
        personality = {
            archetype = personality.archetype ~= nil and text(personality.archetype, "", 48) or nil,
            profile = profile,
            trust = finite(personality.trust, 0),
            bond = finite(personality.bond, 0),
            morale = finite(personality.morale, 55),
            stress = finite(personality.stress, 12),
            memories = memories,
            background = background,
            care = care,
            reveals = reveals,
            ritual = ritual,
            tales = tales,
            flavor = flavor,
            timeTogetherMs = math.max(0, finite(personality.timeTogetherMs, 0)),
            lastEncouragedAt = math.max(0, finite(personality.lastEncouragedAt, 0)),
        },
        objectives = objectiveCopy,
        possessions = possessions,
        inventory = inventorySnapshot,
        productionAction = productionAction,
        skills = captureSkills(actor),
        fitnessSnapshot = captureFitness(actor),
        knownRecipes = persistence.captureKnownRecipes(actor),
        readingPages = persistence.copyReadingPages(anchorDataOk
            and type(anchorData) == "table" and anchorData.SC_ReadingPages),
        vitals = vitals,
        knox = vitals.infected == true,
        downtime = {
            lastCompleted = captureLastDowntime(downtime.lastCompleted),
            tinLoan = SC.Registry.copyTinLoan(downtime.tinLoan),
            facts = downtimeFacts,
            -- Keep the viewer's TV/VHS ledger across the native actor rebuild.
            mediaLines = SC.Registry.copyMediaLines(downtime.mediaLines),
            nextPeeHour = finite(downtime.nextPeeHour, nil),
            lastShowerHour = finite(downtime.lastShowerHour, nil),
            smokingHabit = SC.Registry.savedSmokingHabit(downtime.smokingHabit),
            nextSmokeHour = finite(downtime.nextSmokeHour, nil),
            drinkingHabit = SC.Registry.savedDrinkingHabit(downtime.drinkingHabit),
            nextDrinkHour = finite(downtime.nextDrinkHour, nil),
        },
        vehicle = vehicleCopy,
    }
    if not rescueData.valid(saved, true) then return nil, "invalid rescue injury record" end
    if saved.rescueLeg and not saved.recruited and (not rescueData.owned(saved)
        or not SC.FolkRescue.patient(record, actor)) then return nil, "invalid resident rescue owner" end
    return rescueData.post(saved)
end

function persistence.bindWorldStore(_)
    if type(ModData) ~= "table" or type(ModData.getOrCreate) ~= "function" then
        worldStore = nil
        return false, "global ModData adapter is unavailable"
    end
    local ok, store = pcall(ModData.getOrCreate, SC.Identity.worldSaveKey)
    if not ok or type(store) ~= "table" then
        worldStore = nil
        return false, "global ModData store is unavailable: " .. tostring(store)
    end
    worldStore = store
    return true, store
end

local function worldData()
    if type(worldStore) == "table" then return worldStore end
    local bound, store = persistence.bindWorldStore(false)
    if not bound then return nil, store end
    return store
end

function persistence.stagePeopleJournal(value)
    if type(worldStore) ~= "table" or type(value) ~= "table" then
        return false, "people journal is unavailable"
    end
    local safe, reason = stableCopy(value, 9, 8192, "$.peopleJournal")
    if not safe then return false, reason end
    worldStore.peopleJournal = safe
    return true
end

function persistence.readPeopleJournal()
    local value = worldStore and worldStore.peopleJournal
    if type(value) ~= "table" then return nil end
    return stableCopy(value, 9, 8192, "$.peopleJournal")
end

local function savedActor(document, bucket, id)
    if SC.FolkSaves then return SC.FolkSaves.savedActor(document, bucket, id) end
    local records = type(document) == "table" and document[bucket] or nil
    return type(records) == "table" and records[id] or nil
end

local function handoverExcluded(id)
    return SC.Handover and SC.Handover.retired and SC.Handover.retired(id)==true or false
end
local function excludeHandoverRecords(document)
    if type(document)~='table' then return end
    for _,bucket in ipairs({'companions','factionActors'}) do
        for id in pairs(document[bucket] or {}) do
            if handoverExcluded(id) then
                document[bucket][id]=nil
                if document.baseLife and document.baseLife.residents then document.baseLife.residents[id]=nil end
            end
        end
    end
end

local function subsystemDefinition(field)
    for _, definition in ipairs(SC.SaveSections.definitions()) do
        if definition.field == field then return definition end
    end
    return nil
end

local function scheduledSubsystemSource(definition)
    if type(definition) ~= "table" then
        return nil, "subsystem definition is unavailable", false
    end
    local quarantine = quarantined.subsystems[definition.field]
    if quarantine ~= nil then return quarantine.raw, nil, true end
    if definition.owner and type(definition.owner.export) == "function" then
        local called, value, reason = pcall(definition.owner.export)
        if not called or value == nil and reason ~= nil then
            return nil, tostring(called and reason or value), false
        end
        return value, nil, true
    end
    return nil, nil, true
end

local function scheduledVehicleSource()
    if not SC.Vehicle or type(SC.Vehicle.exportStored) ~= "function" then
        return {}, nil, true
    end
    local called, value, reason = pcall(SC.Vehicle.exportStored)
    if not called or value == nil and reason ~= nil then
        return nil, tostring(called and reason or value), false
    end
    if value ~= nil and type(value) ~= "table" then
        return nil, "vehicle storage export is not a table", false
    end
    return value or {}, nil, true
end

local function scheduledActorVehicleState(actor)
    if not SC.Vehicle or type(SC.Vehicle.stateFor) ~= "function" then
        return nil, nil, true
    end
    local called, value = pcall(SC.Vehicle.stateFor, actor)
    if not called then return nil, tostring(value), false end
    if value ~= nil and type(value) ~= "table" then
        return nil, "actor vehicle state is not a table", false
    end
    local copied, reason = stableCopy(value, 4, 96, "$.actorVehicleProof")
    if reason ~= nil then return nil, reason, false end
    return copied, nil, true
end

local function scheduledActorVehicleOwnership(value)
    if value == nil then return nil, nil, true end
    if type(value) ~= "table" or value.stored == true
        or type(value.vehicle) ~= "table" then
        return nil, "native vehicle ownership is malformed", false
    end
    local id = value.vehicle.id
    local seat = tonumber(value.seat)
    if id == nil or seat == nil then
        return nil, "native vehicle identity or seat is unavailable", false
    end
    -- Coordinates are restore placement, not ownership. A moving vehicle keeps
    -- the same stable runtime identity and seat while x/y/z legitimately change
    -- between scheduled-save slices.
    return {
        stored = false,
        seat = math.floor(seat),
        vehicle = {
            id = id,
            script = tostring(value.vehicle.script or ""),
        },
    }, nil, true
end

local function identityAppend(result, value)
    result[#result + 1] = value ~= nil and value or false
end

local function inventoryIdentitySequence(actor)
    local result, active, expanded, count = {}, {}, {}, 0
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then return nil, "inventory_unavailable" end
    identityAppend(result, inventory)
    local function appendItem(item, depth)
        if item == nil or depth > 12 then
            return item ~= nil and "inventory_cycle_or_depth" or "nil_inventory_item"
        end
        identityAppend(result, item)
        if active[item] then return "inventory_cycle_or_depth" end
        -- Equipment collections normally reference objects already present in
        -- the root inventory. Keep that reference in the identity sequence,
        -- but do not count or walk the same object graph a second time.
        if expanded[item] then return nil end
        active[item], expanded[item], count = true, true, count + 1
        if count > (SC.Config.get("persistenceMaxInventoryItems")) then
            return "inventory_identity_limit"
        end
        -- Work cargo ownership also lives in item ModData. Object membership
        -- alone cannot detect a marker cleared or reassigned after actor capture.
        local dataOk, data = invoke(item, "getModData")
        if dataOk and type(data) == "table" then
            identityAppend(result, data.LF_WorkReceiptId)
            identityAppend(result, data.LF_WorkReceiptState)
            identityAppend(result, data.LF_WorkReceiptBuildId)
            identityAppend(result, data.LF_ProductionOrderId)
        else
            identityAppend(result, false)
            identityAppend(result, false)
            identityAppend(result, false)
            identityAppend(result, false)
        end
        local nestedOk, nested = invoke(item, "getInventory")
        identityAppend(result, nestedOk and nested or false)
        if nestedOk and nested ~= nil then
            local itemsOk, items = invoke(nested, "getItems")
            if not itemsOk or items == nil then return "nested_inventory_unavailable" end
            identityAppend(result, listSize(items))
            for index = 0, listSize(items) - 1 do
                local child, available = liveListItem(items, index)
                if not available then return "inventory_changed" end
                local reason = appendItem(child, depth + 1)
                if reason then return reason end
            end
        end
        local partsOk, parts = invoke(item, "getAllWeaponParts")
        if partsOk and parts ~= nil then
            identityAppend(result, listSize(parts))
            for index = 0, listSize(parts) - 1 do
                local part, available = liveListItem(parts, index)
                if not available then return "inventory_changed" end
                identityAppend(result, part)
            end
        else identityAppend(result, false) end
        active[item] = nil
        captureYieldPoint()
        return nil
    end
    local itemsOk, items = invoke(inventory, "getItems")
    if not itemsOk or items == nil then return nil, "inventory_items_unavailable" end
    identityAppend(result, listSize(items))
    for index = 0, listSize(items) - 1 do
        local item, available = liveListItem(items, index)
        if not available then return nil, "inventory_changed" end
        local reason = appendItem(item, 1)
        if reason then return nil, reason end
    end
    for _, getter in ipairs({ "getPrimaryHandItem", "getSecondaryHandItem" }) do
        local ok, item = invoke(actor, getter)
        identityAppend(result, ok and item or false)
        if ok and item ~= nil then
            local reason = appendItem(item, 1)
            if reason then return nil, reason end
        end
    end
    for _, getter in ipairs({ "getWornItems", "getAttachedItems" }) do
        local ok, collection = invoke(actor, getter)
        if not ok or collection == nil then identityAppend(result, false)
        else
            identityAppend(result, listSize(collection))
            for index = 0, listSize(collection) - 1 do
                local wrapper, available = liveListItem(collection, index)
                if not available then return nil, "inventory_changed" end
                local itemOk, item = invoke(wrapper, "getItem")
                local locationOk, location = invoke(wrapper, "getLocation")
                identityAppend(result, itemOk and item or false)
                identityAppend(result, locationOk and tostring(location) or false)
                if itemOk and item ~= nil then
                    local reason = appendItem(item, 1)
                    if reason then return nil, reason end
                end
            end
        end
    end
    return result
end

persistence._inventoryIdentitySequenceForTests = inventoryIdentitySequence

local function sameIdentitySequence(left, right)
    if type(left) ~= "table" or type(right) ~= "table" or #left ~= #right then return false end
    for index = 1, #left do if left[index] ~= right[index] then return false end end
    return true
end


local function sameStableValue(left, right)
    if type(left) ~= type(right) then return false end
    if type(left) ~= "table" then return left == right end
    for key, value in pairs(left) do
        if not sameStableValue(value, rawget(right, key)) then return false end
    end
    for key in pairs(right) do if rawget(left, key) == nil then return false end end
    return true
end

local function campReturnSaveDetail(job, current)
    if not job or not job.campReturn then return "" end
    local hold = job.campReturnHoldUntil
    local first = job.campReturnRecaptureStartedAt
    return string.format(
        " draftMs=%.0f recaptureMs=%.0f batches=%d dirty=%d batchIndex=%d hold=%s holdLeftMs=%.0f sorterWaits=%d",
        math.max(0, current - (job.startedAt or current)), first and math.max(0, current - first) or 0,
        job.campReturnBatches or 0, job.campReturnDirtyOwners or 0, job.recaptureIndex or 0,
        hold and (current >= hold and "expired"
            or job.campReturnSortingGate and "active" or "released") or "unused",
        hold and math.max(0, hold - current) or 0, job.campReturnSorterWaits or 0)
end

local function logCampReturnSave(job, action, current, detail)
    print("[LivingFellows][persistence:camp-return] action=" .. action
        .. (detail or "") .. campReturnSaveDetail(job, current))
end

local function abortScheduledSave(job, reason, current)
    scheduledSave = nil
    scheduledSaveRetryAt = current + math.max(100,
        SC.Config.get("persistenceRetryDelayMs"))
    local detail = tostring(reason) .. " phase=" .. tostring(job and job.phase)
        .. " index=" .. tostring(job and job.index)
        .. " copying=" .. tostring(job and job.copyJob ~= nil)
        .. " elapsedMs=" .. tostring(math.max(0,
            current - (tonumber(job and job.startedAt) or current)))
        .. campReturnSaveDetail(job, current)
    SC.Diagnostics.report("persistence", nil,
        "scheduled save staging aborted; prior complete document retained", detail)
    return "failed", reason
end

persistence._scheduledSaveForTests = function() return scheduledSave end

function persistence.cancelPendingSave(reason)
    if scheduledSave == nil then return false, "idle" end
    scheduledSave.cancelled = tostring(reason or "cancelled")
    scheduledSave = nil
    return true, "cancelled"
end

local function scheduledRecordsAndAllowance()
    local records, tracked = {}, 0
    for _, record in ipairs(SC.Registry.records()) do
        records[#records + 1] = record
        if persistence.isPersistentRecord(record) then
            tracked = tracked + 1
        end
    end
    local hard = math.max(250,
        SC.Config.get("persistenceCaptureHardDeadlineMs"))
    local allowance = math.min(hard,
        math.max(250, SC.Config.get("persistenceCaptureDeadlineMs"))
            + tracked * math.max(0,
                SC.Config.get("persistenceCapturePerActorMs")))
    return records, tracked, allowance, hard
end

local function scheduledDocument(current)
    return {
        schema = SC.Identity.saveSchema,
        protocol = SC.Identity.bridgeProtocol,
        savedAt = current,
        companions = {}, factionActors = {},
    }
end

local function requestScheduledSave(player, onComplete, remoteCamp, campReturn)
    if remoteArrival then return false, "remote_arrival_save_pending" end
    local keyReady, keyReason = driverKeySaveReady()
    if not keyReady then return false, keyReason end
    local current = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    if scheduledSave ~= nil then
        if (not remoteCamp and not campReturn) or scheduledSave.onComplete ~= nil then
            return onComplete == nil, "already_pending"
        end
        -- A handoff owns its callback. It can replace an ordinary autosave
        -- whose staged document has never been assigned.
        persistence.cancelPendingSave(remoteCamp and "remote camp checkpoint" or "camp return checkpoint")
    end
    if current < scheduledSaveRetryAt then return false, "retry_delayed" end
    local store, reason = worldData()
    if store == nil or saveBlockedReason ~= nil then
        return false, reason or saveBlockedReason
    end
    local records, _, deadlineMs, hardDeadlineMs = scheduledRecordsAndAllowance()
    -- Every tracked actor adds its own capture allowance, within the active
    -- capture cap. Time during which the background lane is not scheduled is
    -- credited back in pulse(), including against that cap.
    local definitions = SC.SaveSections.definitions()
    if remoteCamp then
        -- The controller and slot are finalized only by the native arrival.
        for index = #definitions, 1, -1 do
            local field = definitions[index].field
            if field == "expedition" or field == "viewSlot" then
                table.remove(definitions, index)
            end
        end
    end
    scheduledSave = {
        player = player, store = store, priorDocument = store.document,
        onComplete = onComplete,
        remoteCamp = remoteCamp, campReturn = campReturn,
        subsystemCounts = remoteCamp and {} or nil,
        startedAt = current, lastPulseAt = current,
        deadline = current + deadlineMs,
        hardDeadline = current + math.max(deadlineMs, hardDeadlineMs),
        phase = "subsystems", index = 1,
        definitions = definitions, records = records,
        actorAttempts = {}, actorProofs = {}, restartAttempts = 0,
        document = scheduledDocument(current),
    }
    return true, "requested", scheduledSave
end

function persistence.requestScheduledSave(player, onComplete)
    return requestScheduledSave(player, onComplete)
end

function persistence.requestCampReturnSave(player, onComplete)
    if type(onComplete) ~= "function" then return false, "camp_return_callback_required" end
    return requestScheduledSave(player, onComplete, nil, true)
end

function persistence.requestRemoteCampSave(player, onComplete)
    return requestScheduledSave(player, onComplete, true)
end

function persistence.isScheduledSavePending(job)
    return job ~= nil and job == scheduledSave
end

function persistence.hasScheduledCheckpoint()
    return scheduledSave ~= nil and scheduledSave.onComplete ~= nil
end

function persistence.hasScheduledCampReturn()
    return scheduledSave ~= nil and scheduledSave.campReturn == true
end

function persistence.hasUrgentCampReturnRecapture()
    local job = scheduledSave
    if not job or not job.campReturnRecaptureStartedAt then return false end
    local phase = job.phase
    if phase ~= "recapture" and phase ~= "recapture-copy" and phase ~= "commit" then return false end
    if not job.actorRetryAt then return true end
    local current = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    return current >= job.actorRetryAt
end

function persistence.campReturnHoldsSorting()
    local job = scheduledSave
    if not job or not job.campReturnSortingGate then return false end
    local current = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    return current < job.campReturnHoldUntil
end

function persistence.noteCampReturnSortingWait()
    local job = scheduledSave
    if job and job.campReturnSortingGate then
        job.campReturnSorterWaits = (job.campReturnSorterWaits or 0) + 1
    end
end

-- The camp callback runs in the publication pulse, after the inventory
-- ownership barrier and before another game update can change the trip.
function persistence.refreshCampReturnCheckpoint(document, tripId, slotSqlId)
    if document == nil or document ~= lastDocument or quarantined.subsystems.expedition then return false end
    local definition = subsystemDefinition("expedition")
    local source, _, ready = scheduledSubsystemSource(definition)
    if not ready or type(source) ~= "table" or source.radioSession ~= tripId
        or source.slotSqlId ~= slotSqlId or not source.integration
        or source.integration.tripId ~= tripId then return false end
    local copy, reason = stableCopy(source, definition.depth, definition.entries, "$.expedition")
    if reason ~= nil then return false end
    document.expedition = copy
    document.viewSlot = { schema = 1, slotSqlId = slotSqlId }
    return true
end

local function beginScheduledCopy(job, source, depth, entries, path, assign)
    job.copyJob = SC.StableValue.beginCopy(source, {
        maxDepth = depth, maxEntries = entries, path = path,
    })
    job.copyAssign = assign
end

local function resumeScheduledCopy(job, deadline)
    local status, copied, reason, count = SC.StableValue.resumeCopy(job.copyJob, {
        maxUnits = 256, minUnits = 1, deadline = deadline,
        clock = type(getTimestampMs) == "function" and getTimestampMs or nil,
    })
    if status == "failed" then return false, reason end
    if status == "complete" then
        job.copyAssign(copied, count)
        job.copyJob, job.copyAssign = nil, nil
        return true, "complete"
    end
    return true, "yielded"
end

local function scheduledActor(job, record)
    local proof = {
        record = record, id = record.id, actor = record.actor,
        recruited = record.recruited == true, factionId = record.factionId,
        eligible = persistence.isPersistentRecord(record),
        rescueLeg = record.rescueLeg,
        patientCare = record.patientCare,
        patientBed = SC.Rescue and SC.Rescue.currentBed and SC.Rescue.currentBed(record) or nil,
        adjustmentSerial = record.adjustmentSerial,
        departurePhase = SC.CompanionLife and SC.CompanionLife.departurePhase(record) or nil,
        turning = SC.CompanionLife and SC.CompanionLife.deathCause(record) or nil,
        banditTakenHour = record.formerBandit and record.formerBandit.takenHour,
        banditJoined = record.formerBandit and record.formerBandit.joined,
        householdRefugee = record.householdRefugee,
        refugeeLeaveHour = record.refugeeLeaveHour,
        inactive = type(record.runtime) == "table" and record.runtime.inactive == true,
    }
    job.actorProofs[record] = proof
    if not proof.eligible or record.actor == nil then return true end
    local bucket = persistence.recordSaveBucket(record)
    local destination = job.document[bucket]
    proof.bucket = bucket
    local deadOk, dead = invoke(record.actor, "isDead")
    if not deadOk then return false, "actor death state unavailable" end
    proof.dead = dead == true
    if deadOk and dead == true then return true end
    if proof.inactive then
        local previous = record.runtime.lastStableSnapshot
            or (pending[record.id] and (pending[record.id].raw or pending[record.id].record))
            or savedActor(job.priorDocument, bucket, record.id)
            or savedActor(lastDocument, bucket, record.id)
        local preserved, reason = stableCopy(previous, documentDepthLimit(),
            documentEntryLimit(), "$." .. bucket .. "[" .. tostring(record.id) .. "]")
        if type(preserved) ~= "table" then return false, reason or "no stable snapshot" end
        destination[record.id] = preserved
        return true
    end
    local before, beforeReason = inventoryIdentitySequence(record.actor)
    if before == nil then return false, beforeReason end
    local vehicleState, vehicleReason, vehicleOk = scheduledActorVehicleState(record.actor)
    if not vehicleOk then return false, "actor vehicle state unavailable: "
        .. tostring(vehicleReason) end
    local vehicleOwnership, ownershipReason, ownershipOk =
        scheduledActorVehicleOwnership(vehicleState)
    if not ownershipOk then return false, ownershipReason end
    proof.vehicleOwnership = vehicleOwnership
    local captured, reason = persistence.captureRecord(record, vehicleState, rescueData.worldSave)
    local after, afterReason = inventoryIdentitySequence(record.actor)
    if captured ~= nil and after ~= nil and sameIdentitySequence(before, after) then
        proof.inventory = after
        proof.captured = captured
        destination[record.id] = captured
        return true
    end
    return false, reason or afterReason or "inventory changed during capture"
end

local function resumeScheduledActor(job, record, deadline, clock)
    if job.activeActor == nil or job.activeActor.record ~= record then
        job.activeActor = {
            record = record,
            coroutine = coroutine.create(function() return scheduledActor(job, record) end),
        }
    end
    local units = 0
    captureYieldHook = function()
        units = units + 1
        if units >= 1 and clock() >= deadline then coroutine.yield("capture_yielded") end
    end
    local values = SC.Call.pack(coroutine.resume(job.activeActor.coroutine))
    captureYieldHook = nil
    if values[1] ~= true then
        job.activeActor = nil
        return false, tostring(values[2]), true
    end
    if coroutine.status(job.activeActor.coroutine) ~= "dead" then
        return nil, "yielded", false
    end
    job.activeActor = nil
    return values[2] == true, values[3], true
end


-- A player can splint the patient without moving any of the patient's items.
-- Retry that actor if care changed. Ordinary fracture healing only advances
-- the clock, so publish the current time without spending a recapture.
function rescueData.refresh(actor, captured, outgoing)
    local right = captured.rescueLeg == "right"
    local name = right and "LowerLeg_R" or "LowerLeg_L"
    local leg = actor:getBodyDamage():getBodyPart(right and BodyPartType.LowerLeg_R or BodyPartType.LowerLeg_L)
    local time = leg:getFractureTime()
    if not SC.StableValue.isFinite(time) then return false end
    for index, saved in ipairs(captured.vitals.parts) do
        if saved.type == name then
            if saved.splint ~= leg:isSplint() or saved.splintFactor ~= leg:getSplintFactor()
                or saved.splintItem ~= leg:getSplintItem()
                or saved.splintXp ~= nil and saved.splintXp ~= leg:isGetSplintXp() then
                return false
            end
            local row = outgoing.vitals.parts[index]
            if row.type ~= name then return false end
            saved.fractureTime, row.fractureTime = time, time
            return true
        end
    end
    return false
end

local function verifyScheduledOwnership(job)
    if job.workConsistencyRevision ~= nil then
        local owner = SC.BaseLife
        local called, revision = false, nil
        if owner ~= nil and type(owner.workConsistencyRevision) == "function" then
            called, revision = pcall(owner.workConsistencyRevision)
        end
        if not called or revision ~= job.workConsistencyRevision then
            return false, "gather work ownership changed during scheduled capture"
        end
    end
    -- A diary page changes a book's content without moving it, so the actor
    -- inventory identity sequence cannot see it. The diary controller and
    -- every captured book must come from the same content revision.
    if job.diaryContentRevision ~= nil then
        local owner = SC.Diary
        local called, revision = false, nil
        if owner ~= nil and type(owner.contentRevision) == "function" then
            called, revision = pcall(owner.contentRevision)
        end
        if not called or revision ~= job.diaryContentRevision then
            return false, "diary content changed during scheduled capture"
        end
    end
    local listed, currentRecords = pcall(SC.Registry.records)
    if not listed or type(currentRecords) ~= "table" or #currentRecords ~= #job.records then
        return false, "registry changed during scheduled capture"
    end
    local currentById = {}
    for _, record in ipairs(currentRecords) do
        if currentById[record.id] ~= nil then return false, "registry contains duplicate ids" end
        currentById[record.id] = record
    end
    local changedOwners, inventoryReason
    for _, original in ipairs(job.records) do
        local proof = job.actorProofs[original]
        local current = proof and currentById[proof.id] or nil
        if proof == nil or current ~= proof.record or current.actor ~= proof.actor
            or (current.recruited == true) ~= proof.recruited
            or current.rescueLeg ~= proof.rescueLeg
            or current.patientCare ~= proof.patientCare
            or (SC.Rescue and SC.Rescue.currentBed and SC.Rescue.currentBed(current) or nil) ~= proof.patientBed
            or proof.captured and proof.captured.rescueLeg ~= proof.rescueLeg
            or current.factionId ~= proof.factionId
            or SC.CompanionLife and (SC.CompanionLife.departurePhase(current) ~= proof.departurePhase
                or SC.CompanionLife.deathCause(current) ~= proof.turning)
            or (current.formerBandit and current.formerBandit.takenHour) ~= proof.banditTakenHour
            or (current.formerBandit and current.formerBandit.joined) ~= proof.banditJoined
            or current.householdRefugee ~= proof.householdRefugee
            or current.refugeeLeaveHour ~= proof.refugeeLeaveHour then
            return false, "registry lifecycle changed during scheduled capture"
        end
        local inactive = type(current.runtime) == "table" and current.runtime.inactive == true
        if inactive ~= proof.inactive then
            return false, "actor activity changed during scheduled capture: "
                .. tostring(proof.id)
        end
        if proof.eligible and proof.actor ~= nil then
            if type(current.runtime) == "table" and current.runtime.adjustmentPending then
                return false, "native adjustment is unsettled"
            end
            if current.adjustmentSerial ~= proof.adjustmentSerial then
                return false, "actor adjustment changed before scheduled commit: "
                    .. tostring(proof.id), proof.record
            end
            local deadOk, dead = invoke(proof.actor, "isDead")
            if not deadOk or (dead == true) ~= proof.dead then
                return false, "actor life state changed during scheduled capture: "
                    .. tostring(proof.id)
            end
            if proof.inventory ~= nil then
                local identity, reason = inventoryIdentitySequence(proof.actor)
                if identity == nil or not sameIdentitySequence(proof.inventory, identity) then
                    -- A readable identity names the one owner that can be
                    -- recaptured; an unreadable inventory must fail closed.
                    local detail = "inventory ownership changed before scheduled commit: "
                        .. tostring(proof.id) .. ": " .. tostring(reason or "identity mismatch")
                    if identity == nil or not job.campReturn then
                        return false, detail, identity ~= nil and proof.record or nil
                    end
                    changedOwners = changedOwners or {}
                    changedOwners[#changedOwners + 1] = proof.record
                    inventoryReason = inventoryReason or detail
                end
            end
            local vehicleState, vehicleReason, vehicleOk =
                scheduledActorVehicleState(proof.actor)
            local vehicleOwnership, ownershipReason, ownershipOk =
                scheduledActorVehicleOwnership(vehicleState)
            if not vehicleOk or not ownershipOk
                or not sameStableValue(proof.vehicleOwnership, vehicleOwnership) then
                return false, "actor vehicle state changed before scheduled commit: "
                    .. tostring(proof.id) .. ": "
                    .. tostring(vehicleReason or ownershipReason or "identity mismatch")
            end
            if (vehicleState ~= nil or current.rescueLeg ~= nil) and proof.captured ~= nil then
                local position = capturePosition(current, proof.actor, rescueData.worldSave)
                if current.rescueLeg ~= nil and (vehicleState ~= nil or not rescueData.point(position)) then
                    return false, "actor rescue position unavailable before scheduled commit: "
                        .. tostring(proof.id)
                end
                if position == nil or position.x == nil or position.y == nil then
                    return false, "actor vehicle position unavailable before scheduled commit: "
                        .. tostring(proof.id)
                end
                -- Publish the current coherent placement while retaining the
                -- inventory snapshot captured earlier. Identity/seat changes
                -- still fail the barrier above.
                proof.captured.vehicle = vehicleState
                proof.captured.position = position
                local outgoingBucket = type(job.outgoing) == "table"
                    and job.outgoing[proof.bucket] or nil
                local outgoingRecord = type(outgoingBucket) == "table"
                    and outgoingBucket[proof.id] or nil
                if type(outgoingRecord) ~= "table" then
                    return false, "staged actor record unavailable before scheduled commit: "
                        .. tostring(proof.id)
                end
                outgoingRecord.vehicle = vehicleState
                outgoingRecord.position = position
                if current.rescueLeg ~= nil then
                    if not current.recruited and (not rescueData.owned(outgoingRecord)
                        or not SC.FolkRescue.patient(current, proof.actor)
                        or not rescueData.inDocument(outgoingRecord, job.outgoing)) then
                        return false, "resident rescue owner changed before scheduled commit"
                    end
                    local read, same = pcall(rescueData.refresh, proof.actor, proof.captured, outgoingRecord)
                    if not read or not same then
                        return false, "rescue treatment changed before scheduled commit: "
                            .. tostring(proof.id), proof.record
                    end
                    proof.captured.order.anchor = copiedPosition(position)
                    outgoingRecord.order.anchor = copiedPosition(position)
                end
            end
        end
    end

    local stored, storedReason, storedOk = scheduledVehicleSource()
    if not storedOk then
        return false, "vehicle storage export failed: " .. tostring(storedReason)
    end
    local vehicleProof, vehicleReason = stableCopy(stored,
        documentDepthLimit(), documentEntryLimit(), "$.vehicleCommitProof")
    if vehicleReason ~= nil or not sameStableValue(job.vehicleProof or {}, vehicleProof or {}) then
        return false, "vehicle storage changed during scheduled capture: "
            .. tostring(vehicleReason or "identity mismatch")
    end

    local tradeDefinition = subsystemDefinition("tradeRecovery")
    local tradeSource, tradeReason, tradeOk = scheduledSubsystemSource(tradeDefinition)
    if not tradeOk then return false, "tradeRecovery export failed: " .. tostring(tradeReason) end
    local tradeProof, copyReason = stableCopy(tradeSource, tradeDefinition.depth,
        tradeDefinition.entries, "$.tradeRecoveryCommitProof")
    if copyReason ~= nil or not sameStableValue(job.tradeRecoveryProof, tradeProof) then
        return false, "trade recovery changed during scheduled capture: "
            .. tostring(copyReason or "identity mismatch")
    end
    if job.traderProof ~= nil and (not SC.TraderVisits
        or SC.TraderVisits.saveProof() ~= job.traderProof) then
        return false, "trader visit changed during scheduled capture"
    end
    if changedOwners then return false, inventoryReason, nil, changedOwners end
    return true
end

local function sameFloorCustody(saved, live)
    local before, after = saved.target or {}, live.target or {}
    return saved.assignedId == live.assignedId
        and sameStableValue(before.floorCargo, after.floorCargo)
        and sameStableValue(before.floorStack, after.floorStack)
end

local function refreshScheduledFloorCustody(outgoing)
    local owner = SC.BaseLife
    local live = owner and type(owner.active) == "function" and owner.active() or nil
    if not live then return true end
    local saved = outgoing.baseLife and outgoing.baseLife.bases and outgoing.baseLife.bases[live.id]
    if not saved then return false, "floor work ownership changed before scheduled commit: camp unavailable" end
    local currentJobs, savedJobs = {}, {}
    for _, row in ipairs(live.jobs or {}) do
        if row.type == "sort_floor" then currentJobs[row.id] = row end
    end
    for _, row in ipairs(saved.jobs or {}) do
        if row.type == "sort_floor" then savedJobs[row.id] = row end
    end
    for id, row in pairs(currentJobs) do
        if row.target and row.target.floorCargo and not savedJobs[id] then
            -- A new job also has a new serial and queue entry. Take a fresh
            -- snapshot instead of merging a job into an older camp ledger.
            return false, "floor work ownership changed before scheduled commit: new owned job " .. tostring(id)
        end
    end
    local rows = saved.jobs or {}
    for index = #rows, 1, -1 do
        local row = rows[index]
        if row.type == "sort_floor" then
            local current = currentJobs[row.id]
            if not current then
                table.remove(rows, index)
            elseif not sameFloorCustody(row, current) then
                local copy, reason = stableCopy(current, 12, 512,
                    "$.baseLife.floorJob[" .. tostring(row.id) .. "]")
                if not copy or reason then return false, "floor job capture failed: " .. tostring(reason) end
                rows[index] = copy
            end
        end
    end
    return true
end

local function notifySaved()
    if SC.Lifecycle and SC.Lifecycle.has("persistence-after-save") then
        SC.Lifecycle.notify("persistence-after-save")
    end
end

local function assignSaveDocument(store, outgoing, priorDocument)
    if SC.FolkSaves then SC.FolkSaves.pack(outgoing) end
    local assigned, assignmentReason = pcall(function() store.document = outgoing end)
    if not assigned then
        local rolledBack, rollbackReason = pcall(function() store.document = priorDocument end)
        return false, "save assignment failed: " .. tostring(assignmentReason)
            .. (rolledBack and "" or "; rollback failed: " .. tostring(rollbackReason))
    end
    lastDocument = outgoing
    return true
end

local function notifyRestored()
    if SC.Lifecycle and SC.Lifecycle.has("persistence-after-restore") then
        SC.Lifecycle.notify("persistence-after-restore")
    end
end

local function commitScheduled(job, outgoing)
    -- A remote draft contains only passive data. Keep the live save assigned
    -- and let the arrival callback re-export current state before using it.
    if job.remoteCamp then return true end
    -- The staged copies span frames, but publication is guarded by one final
    -- main-thread ownership barrier. No game/container mutation can interleave
    -- between this exact revalidation and the assignment below.
    local coherent, coherenceReason, changedRecord, changedOwners = verifyScheduledOwnership(job)
    if not coherent then return false, coherenceReason, changedRecord, changedOwners end
    if job.campReturn then
        -- Floor receipt fields move with the exact item. Refresh their rows
        -- at the ownership barrier so a matching actor position does not
        -- publish an older claim for an item already taken or deposited.
        local ready, reason = refreshScheduledFloorCustody(outgoing)
        if not ready then return false, reason end
    end
    excludeHandoverRecords(outgoing)
    local saved, reason = assignSaveDocument(job.store, outgoing, job.priorDocument)
    if not saved then return false, reason end
    notifySaved()
    return true
end

local function actorRetryLimit()
    return math.max(0, math.floor(SC.Config.get("persistenceActorRetryLimit")))
end

local function retryScheduledActor(job, record, reason, current)
    local attempts = (job.actorAttempts[record.id] or 0) + 1
    job.actorAttempts[record.id] = attempts
    if attempts > actorRetryLimit() then return false end
    if reason == "inventory_changed" or reason == "inventory changed during capture" then
        -- Transfers can edit the same inventory on several successive
        -- updates. Give that burst time to settle before spending a retry.
        job.actorRetryAt = current + 250
    end
    return true
end

local function beginCampReturnRecapture(job, records, current)
    job.campReturnDirtyOwners = #records
    for _, record in ipairs(records) do
        local attempts = job.actorAttempts[record.id] or 0
        if attempts >= actorRetryLimit() then
            logCampReturnSave(job, "recapture_limit", current,
                " owner=" .. tostring(record.id) .. " attempts=" .. attempts)
            return false
        end
    end
    -- Keep one wall-clock window per draft, even after a restart. All normal
    -- floor effects defer at their commit boundary so newly dirty workers
    -- cannot invalidate the rest of the roster during a recapture batch.
    job.campReturnHoldUntil = job.campReturnHoldUntil or current + 4000
    job.campReturnSortingGate = current < job.campReturnHoldUntil
    for _, record in ipairs(records) do
        job.actorAttempts[record.id] = (job.actorAttempts[record.id] or 0) + 1
    end
    if SC.Performance and type(SC.Performance.count) == "function" then
        SC.Performance.count("persistence.camp-return.recapture-owners", #records)
    end
    job.campReturnRecaptureStartedAt = job.campReturnRecaptureStartedAt or current
    job.campReturnBatchStartedAt = current
    job.campReturnBatches = (job.campReturnBatches or 0) + 1
    job.recaptureOwners, job.recaptureIndex = records, 1
    job.recaptureRecord, job.phase = records[1], "recapture"
    logCampReturnSave(job, "recapture_begin", current)
    return true
end

local function restartableScheduledReason(reason)
    reason = tostring(reason or "")
    local prefixes = {
        "gather work ownership changed",
        "floor work ownership changed",
        "diary content changed",
        "registry changed",
        "registry lifecycle changed",
        "actor activity changed",
        "actor life state changed",
        "actor vehicle state changed",
        "actor rescue position unavailable",
        "actor vehicle position unavailable",
        "staged actor record unavailable",
        "vehicle storage changed",
        "trade recovery changed",
        "trader visit changed",
    }
    for _, prefix in ipairs(prefixes) do
        if string.find(reason, prefix, 1, true) == 1 then return true end
    end
    return false
end

local function restartScheduledCapture(job, current, reason)
    local attempts = (tonumber(job.restartAttempts) or 0) + 1
    local limit = math.max(0, math.floor(SC.Config.get("persistenceSnapshotRestartLimit")))
    if attempts > limit then
        return false, tostring(reason) .. "; coherent snapshot restart limit exceeded"
    end
    local records, _, allowance = scheduledRecordsAndAllowance()
    job.restartAttempts = attempts
    job.records = records
    job.definitions = SC.SaveSections.definitions()
    job.phase, job.index = "subsystems", 1
    job.document = scheduledDocument(current)
    job.actorAttempts, job.actorProofs = {}, {}
    job.copyJob, job.copyAssign, job.activeActor = nil, nil, nil
    job.workConsistencyRevision, job.diaryContentRevision = nil, nil
    job.vehicleProof, job.tradeRecoveryProof, job.traderProof = nil, nil, nil
    job.pendingKeys, job.quarantineEntries = nil, nil
    job.outgoing, job.recaptureRecord = nil, nil
    job.recaptureOwners, job.recaptureIndex, job.campReturnSortingGate = nil, nil, nil
    job.campReturnRecaptureStartedAt, job.campReturnBatchStartedAt = nil, nil
    -- A restart discards every staged fragment and therefore earns a fresh
    -- soft allowance, but never more than the job's active-work hard cap.
    job.deadline = math.min(tonumber(job.hardDeadline) or current + allowance,
        current + allowance)
    return true, "snapshot_restarted"
end

function persistence.pulse()
    if remoteArrival then persistence.cancelPendingSave("remote arrival") return "idle" end
    local job = scheduledSave
    if job == nil then return "idle" end
    local clock = type(getTimestampMs) == "function" and getTimestampMs
        or function() return math.floor((os.clock and os.clock() or 0) * 1000) end
    local current = tonumber(clock()) or 0
    local keyReady, keyReason = driverKeySaveReady()
    if not keyReady then return abortScheduledSave(job, keyReason, current) end
    -- The deadline bounds live capture work. Real time spent paused, loading or
    -- with the background lane deferred by busy frames is not capture work, so
    -- any delay past the grace shifts both the soft deadline and active-work
    -- hard cap. A static wall-clock hard cap made a healthy save fail merely
    -- because the 2 ms scheduler deferred this background lane for long enough.
    -- Regular pulses still consume the same bounded active-work allowance.
    local gap = current - (tonumber(job.lastPulseAt) or current)
    job.lastPulseAt = current
    local grace = math.max(0, SC.Config.get("persistencePulseGapGraceMs"))
    if gap > grace then
        local deferred = gap - grace
        job.deadline = job.deadline + deferred
        if tonumber(job.hardDeadline) then job.hardDeadline = job.hardDeadline + deferred end
    end
    if current >= job.deadline then return abortScheduledSave(job, "capture deadline exceeded", current) end
    if job.actorRetryAt and current < job.actorRetryAt then return "yielded", "inventory_settling" end
    job.actorRetryAt = nil
    local sliceDeadline = current + math.max(0.1,
        SC.Config.get("persistenceSliceBudgetMs"))
    local progressed = false
    repeat
        progressed = true
        if job.copyJob ~= nil then
            local ok, status = resumeScheduledCopy(job, sliceDeadline)
            if not ok then return abortScheduledSave(job, status, current) end
            if status == "yielded" then return "yielded" end
        elseif job.phase == "subsystems" then
            local definition = job.definitions[job.index]
            if definition == nil then
                job.phase, job.index = job.remoteCamp and "commit" or "actors", 1
            else
                local field = definition.field
                if not job.remoteCamp and field == "baseLife" and definition.owner ~= nil
                    and type(definition.owner.workConsistencyRevision) == "function" then
                    local revisionOk, revision = pcall(
                        definition.owner.workConsistencyRevision)
                    if not revisionOk or type(revision) ~= "number" then
                        return abortScheduledSave(job,
                            "baseLife work consistency revision unavailable", current)
                    end
                    job.workConsistencyRevision = revision
                end
                if not job.remoteCamp and field == "diaries" and definition.owner ~= nil
                    and type(definition.owner.contentRevision) == "function" then
                    local revisionOk, revision = pcall(definition.owner.contentRevision)
                    if not revisionOk or type(revision) ~= "number" then
                        return abortScheduledSave(job,
                            "diary content revision unavailable", current)
                    end
                    job.diaryContentRevision = revision
                end
                local trader = field == "traderVisits" and quarantined.subsystems[field] == nil
                    and definition.owner or nil
                local traderProof = trader and trader.saveProof()
                local source, sourceReason, sourceOk = scheduledSubsystemSource(definition)
                if trader and (type(traderProof) ~= "string" or trader.saveProof() ~= traderProof) then
                    return abortScheduledSave(job, "trader visit changed during snapshot", current)
                end
                if trader then job.traderProof = traderProof end
                if not sourceOk then
                    return abortScheduledSave(job, definition.field .. " export failed: "
                        .. tostring(sourceReason), current)
                end
                local depth = job.remoteCamp and math.min(definition.depth, documentDepthLimit() - 1)
                    or definition.depth
                beginScheduledCopy(job, source, depth, definition.entries,
                    "$." .. field, function(copied, count)
                        job.document[field] = copied
                        if field == "tradeRecovery" then job.tradeRecoveryProof = copied end
                        if job.remoteCamp then job.subsystemCounts[field] = count end
                    end)
                job.index = job.index + 1
            end
        elseif job.phase == "actors" then
            local record = job.records[job.index]
            if record == nil then job.phase, job.index = "vehicle", 1
            else
                local ok, reason, complete = resumeScheduledActor(
                    job, record, sliceDeadline, clock)
                if complete ~= true then return "yielded", reason end
                if not ok then
                    if not retryScheduledActor(job, record, reason, current) then
                        return abortScheduledSave(job, "active companion capture failed: "
                            .. tostring(record.id) .. ": " .. tostring(reason), current)
                    end
                    return "yielded", "actor_retry"
                end
                job.index = job.index + 1
            end
        elseif job.phase == "vehicle" then
            local stored, storedReason, storedOk = scheduledVehicleSource()
            if not storedOk then
                return abortScheduledSave(job, "vehicle storage export failed: "
                    .. tostring(storedReason), current)
            end
            job.phase = "vehicle-copy"
            beginScheduledCopy(job, stored, documentDepthLimit(), documentEntryLimit(),
                "$.vehicleStorage", function(copied)
                    job.vehicleProof = copied or {}
                    for id, entry in pairs(job.vehicleProof) do
                        job.document.companions[id] = entry
                    end
                    job.phase, job.index = "pending", 1
                    job.pendingKeys = sortedKeys(pending)
                end)
        elseif job.phase == "vehicle-copy" then
            return "yielded", "vehicle_copy_pending"
        elseif job.phase == "pending" then
            local id = job.pendingKeys[job.index]
            if id == nil then
                job.phase, job.index = "quarantine", 1
                job.quarantineEntries = {}
                for _, bucket in ipairs({ "companions", "factionActors" }) do
                    for key, entry in pairs(quarantined[bucket]) do
                        job.quarantineEntries[#job.quarantineEntries + 1] = {
                            bucket = bucket, id = key, source = entry.raw,
                        }
                    end
                end
            else
                local entry = pending[id]
                job.index = job.index + 1
                if entry ~= nil then
                    local bucket = entry.bucket == "factionActors" and "factionActors" or "companions"
                    local source = type(entry.raw) == "table" and entry.raw or entry.record
                    if type(source) == "table" and job.document[bucket][id] == nil then
                        beginScheduledCopy(job, source, documentDepthLimit(), documentEntryLimit(),
                            "$.pending[" .. tostring(id) .. "]", function(copied)
                                job.document[bucket][id] = copied
                            end)
                    end
                end
            end
        elseif job.phase == "quarantine" then
            local entry = job.quarantineEntries[job.index]
            if entry == nil then job.phase = "final"
            else
                job.index = job.index + 1
                if job.document[entry.bucket][entry.id] == nil then
                    beginScheduledCopy(job, entry.source, documentDepthLimit(),
                        documentEntryLimit(), "$." .. entry.bucket .. "["
                            .. tostring(entry.id) .. "]", function(copied)
                                job.document[entry.bucket][entry.id] = copied
                            end)
                end
            end
        elseif job.phase == "final" then
            job.phase = "commit"
            beginScheduledCopy(job, job.document, documentDepthLimit(), documentEntryLimit(),
                "$", function(copied) job.outgoing = copied end)
        elseif job.phase == "commit" then
            local ok, reason, changedRecord, changedOwners = commitScheduled(job, job.outgoing)
            if ok then
                scheduledSave, scheduledSaveRetryAt = nil, 0
                if job.campReturn and SC.Performance and type(SC.Performance.count) == "function" then
                    SC.Performance.count("persistence.camp-return.committed")
                end
                if job.campReturn then logCampReturnSave(job, "checkpoint_published", current) end
                if job.onComplete then
                    if job.remoteCamp then activeRemoteCampDraft = job end
                    local called, issue = pcall(job.onComplete, job.outgoing)
                    if job.remoteCamp then activeRemoteCampDraft = nil end
                    if not called then
                        SC.Diagnostics.report("persistence", nil, "scheduled save callback failed", issue)
                    end
                end
                return "complete", job.outgoing
            end
            if changedOwners then
                if not beginCampReturnRecapture(job, changedOwners, current) then
                    return abortScheduledSave(job, reason, current)
                end
            elseif changedRecord == nil then
                if restartableScheduledReason(reason) then
                    local restarted, restartReason = restartScheduledCapture(job, current, reason)
                    if restarted then return "yielded", restartReason end
                    return abortScheduledSave(job, restartReason, current)
                end
                return abortScheduledSave(job, reason, current)
            else
                local attempts = (job.actorAttempts[changedRecord.id] or 0) + 1
                job.actorAttempts[changedRecord.id] = attempts
                if attempts > actorRetryLimit() then return abortScheduledSave(job, reason, current) end
                -- Ordinary autosaves recapture the reported owner as before.
                job.phase, job.recaptureRecord = "recapture", changedRecord
            end
        elseif job.phase == "recapture" then
            local record = job.recaptureRecord
            local ok, reason, complete = resumeScheduledActor(
                job, record, sliceDeadline, clock)
            if complete ~= true then return "yielded", reason end
            if not ok then
                if not retryScheduledActor(job, record, reason, current) then
                    return abortScheduledSave(job, "active companion capture failed: "
                        .. tostring(record.id) .. ": " .. tostring(reason), current)
                end
                return "yielded", "actor_retry"
            end
            local proof = job.actorProofs[record]
            local bucket = proof and proof.bucket or nil
            local staged = bucket and job.document[bucket][record.id] or nil
            local outgoingBucket = bucket and type(job.outgoing) == "table"
                and job.outgoing[bucket] or nil
            if type(staged) ~= "table" or type(outgoingBucket) ~= "table" then
                return abortScheduledSave(job, "recaptured actor record unavailable: "
                    .. tostring(record.id), current)
            end
            job.phase = "recapture-copy"
            beginScheduledCopy(job, staged, documentDepthLimit(), documentEntryLimit(),
                "$." .. bucket .. "[" .. tostring(record.id) .. "]", function(copied)
                    outgoingBucket[record.id] = copied
                    if job.recaptureOwners then
                        job.recaptureIndex = job.recaptureIndex + 1
                        job.recaptureRecord = job.recaptureOwners[job.recaptureIndex]
                    else
                        job.recaptureRecord = nil
                    end
                    if job.recaptureRecord then job.phase = "recapture"
                    else
                        if job.campReturnBatchStartedAt then
                            local finished = tonumber(clock()) or current
                            local elapsed = math.max(0, finished - job.campReturnBatchStartedAt)
                            logCampReturnSave(job, "recapture_ready", finished,
                                string.format(" batchMs=%.0f", elapsed))
                            job.campReturnBatchStartedAt = nil
                        end
                        job.recaptureOwners, job.recaptureIndex, job.phase = nil, nil, "commit"
                    end
                end)
        elseif job.phase == "recapture-copy" then
            return "yielded", "recapture_copy_pending"
        else
            return abortScheduledSave(job, "unknown staging phase", current)
        end
    until clock() >= sliceDeadline
    return progressed and "yielded" or "idle"
end

local function remoteSaveClock()
    local performance = SC.Performance
    if performance and type(performance.preciseNowMs) == "function"
        and type(performance.record) == "function" then return performance.preciseNowMs() end
    return nil
end

local function recordRemoteSaveTime(phase, startedAt)
    local finishedAt = startedAt and remoteSaveClock()
    if finishedAt then
        SC.Performance.record("expedition.return." .. phase, nil, math.max(0, finishedAt - startedAt))
    end
end

local function saveWorld(arrival)
    if arrival and (arrival.transaction ~= remoteArrival or remoteArrival.durable) then
        return false, "remote_arrival_transaction_mismatch"
    end
    if remoteArrival and not arrival and not remoteArrival.capturing and not remoteArrival.durable then
        return false, "remote_arrival_save_pending"
    end
    local keyReady, keyReason = driverKeySaveReady()
    if not keyReady then return false, keyReason end
    persistence.cancelPendingSave("synchronous save")
    local store, storeReason = worldData()
    if store == nil then
        return false, storeReason
    end
    if saveBlockedReason ~= nil then
        return false, "save document is preserved without overwrite: " .. saveBlockedReason
    end
    local draft = arrival and arrival.transaction.owner == "camp" and activeRemoteCampDraft or nil
    if draft and (draft.store ~= store or draft.priorDocument ~= store.document) then draft = nil end
    local buildStarted = arrival and remoteSaveClock() or nil
    local document = {
        schema = SC.Identity.saveSchema,
        protocol = SC.Identity.bridgeProtocol,
        savedAt = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0,
        companions = {},
        factionActors = {},
    }
    local subsystemEntries = 0
    local reusedSubsystems = 0
    local subsystemDefinitions = SC.SaveSections.definitions()
    for _, definition in ipairs(subsystemDefinitions) do
        local source
        local quarantine = quarantined.subsystems[definition.field]
        if arrival and definition.field == arrival.transaction.field then
            source = arrival.finalized
        elseif arrival and definition.field == "viewSlot" then
            source = arrival.viewSlot
        elseif remoteArrival and remoteArrival.durable
            and definition.field == (remoteArrival.field or "expedition") then
            source = remoteArrival.document[definition.field]
        elseif remoteArrival and remoteArrival.durable and definition.field == "viewSlot" then
            source = remoteArrival.document.viewSlot
        elseif quarantine ~= nil then
            source = quarantine.raw
        elseif definition.owner ~= nil and type(definition.owner.export) == "function" then
            local called, value, exportReason = pcall(definition.owner.export)
            if not called then
                return false, definition.field .. " export failed: " .. tostring(value)
            end
            if value == nil and exportReason ~= nil then
                return false, definition.field .. " export failed: "
                    .. tostring(exportReason)
            end
            source = value
        end
        local copied, reason, entries
        local stagedCount = draft and draft.subsystemCounts[definition.field]
        if stagedCount ~= nil and sameStableValue(draft.document[definition.field], source) then
            copied, entries = draft.document[definition.field], stagedCount
            if entries > 0 then reusedSubsystems = reusedSubsystems + 1 end
        else
            local depth = draft and math.min(definition.depth, documentDepthLimit() - 1)
                or definition.depth
            copied, reason, entries = stableCopy(source, depth, definition.entries,
                "$." .. definition.field)
        end
        if reason ~= nil then
            return false, definition.field .. " cannot be preserved completely: "
                .. tostring(reason)
        end
        if draft then subsystemEntries = subsystemEntries + entries end
        document[definition.field] = copied
    end
    local priorDocument = store.document
    local matchedCrew = 0
    for _, record in ipairs(SC.Registry.records()) do
        if persistence.isPersistentRecord(record) and record.actor ~= nil then
            local priorBucket = persistence.recordSaveBucket(record)
            local destination = document[priorBucket]
            local deadOk, dead = invoke(record.actor, "isDead")
            local inactive = type(record.runtime) == "table" and record.runtime.inactive == true
            local member = arrival and arrival.byId[record.id]
            if member then
                if record ~= member.registryRecord or record.actor ~= member.actor
                    or record.recruited ~= true or not deadOk or dead ~= false or inactive then
                    return false, "remote_arrival_member_changed_before_save"
                end
                matchedCrew = matchedCrew + 1
                destination[record.id] = member.raw
            elseif remoteArrival and remoteArrival.durable and remoteArrival.byId[record.id] then
                destination[record.id] = remoteArrival.byId[record.id].raw
            elseif deadOk and dead == true then
                -- Death is permanent as soon as native health reaches zero. Do
                -- not retain a prior snapshot while the corpse animation is
                -- still finishing, or the companion would return after load.
            elseif inactive then
                local previous = record.runtime.lastStableSnapshot
                    or (pending[record.id]
                        and (pending[record.id].raw or pending[record.id].record))
                    or savedActor(priorDocument, priorBucket, record.id)
                    or savedActor(lastDocument, priorBucket, record.id)
                local preserved, preserveReason = stableCopy(previous,
                    documentDepthLimit(), documentEntryLimit(),
                    "$." .. priorBucket .. "[" .. tostring(record.id) .. "]")
                if type(preserved) ~= "table" then
                    SC.Diagnostics.report("persistence", record.id,
                        "save transaction aborted; quarantined actor has no stable snapshot")
                    return false, "quarantined companion has no prior stable snapshot: "
                        .. tostring(record.id) .. ": " .. tostring(preserveReason)
                end
                destination[record.id] = preserved
            else
                local vehicleState = SC.Vehicle ~= nil and type(SC.Vehicle.stateFor) == "function"
                    and SC.Vehicle.stateFor(record.actor) or nil
                local captured, reason = persistence.captureRecord(record, vehicleState, rescueData.worldSave)
                if captured ~= nil then
                    if captured.rescueLeg and not captured.recruited and not rescueData.inDocument(captured, document) then
                        return false, "resident rescue owner missing from faction export"
                    end
                    destination[record.id] = captured
                else
                    SC.Diagnostics.report("persistence", record.id,
                        "save transaction aborted; prior snapshot retained", reason)
                    return false, "active companion capture failed: " .. tostring(record.id)
                        .. ": " .. tostring(reason)
                end
            end
        end
    end
    if SC.Vehicle ~= nil and type(SC.Vehicle.exportStored) == "function" then
        for id, stored in pairs(SC.Vehicle.exportStored()) do
            document.companions[id] = stored
        end
    end
    for id, entry in pairs(pending) do
        -- Activation works from the validated/normalized record, but a record
        -- that has not activated yet is still caller-owned save data. Re-emit
        -- the accepted raw copy so retries, backoff and terminal quarantine do
        -- not silently migrate legacy fields or discard forward-compatible
        -- values. Keep the original bucket as well: normalization must never
        -- move a record between companions and factionActors.
        local source = type(entry.raw) == "table" and entry.raw or entry.record
        if type(source) == "table" then
            local bucket = entry.bucket
            if bucket ~= "companions" and bucket ~= "factionActors" then
                bucket = entry.record and entry.record.recruited == true
                    and "companions" or "factionActors"
            end
            local destination = document[bucket]
            if destination[id] == nil then
                local copied, reason = stableCopy(source,
                    documentDepthLimit(), documentEntryLimit(),
                    "$.pending[" .. tostring(id) .. "]")
                if copied == nil then
                    return false, "pending companion cannot be preserved: " .. tostring(id)
                        .. ": " .. tostring(reason)
                end
                destination[id] = copied
            end
        end
    end
    for _, bucket in ipairs({ "companions", "factionActors" }) do
        for id, entry in pairs(quarantined[bucket]) do
            if document[bucket][id] == nil then
                local copied, reason = stableCopy(entry.raw,
                    documentDepthLimit(), documentEntryLimit(),
                    "$." .. bucket .. "[" .. tostring(id) .. "]")
                if copied == nil then
                    return false, "quarantined record cannot be preserved: "
                        .. tostring(id) .. ": " .. tostring(reason)
                end
                document[bucket][id] = copied
            end
        end
    end
    if arrival then
        if matchedCrew ~= #arrival.members then return false, "remote_arrival_member_changed_before_save" end
        -- As in an ordinary save, exclude handover entries before installing
        -- the exact remote crew that owns these arrival receipts.
        excludeHandoverRecords(document)
        for _, member in ipairs(arrival.members) do document.companions[member.id] = member.raw end
        recordRemoteSaveTime("build-document", buildStarted)
    end
    local copyStarted = arrival and remoteSaveClock() or nil
    local outgoing, outgoingReason
    if draft then
        -- All other fields are isolated, strict copies fetched or revalidated
        -- in this same call. Only the fresh actor buckets still need copying.
        local remaining = documentEntryLimit() - subsystemEntries
        if remaining >= 6 then
            outgoing, outgoingReason = stableCopy({
                schema = document.schema, protocol = document.protocol, savedAt = document.savedAt,
                companions = document.companions, factionActors = document.factionActors,
            }, documentDepthLimit(), remaining, "$")
        else
            outgoingReason = "stable value limit exceeded at $"
        end
        if outgoing then
            for _, definition in ipairs(subsystemDefinitions) do
                outgoing[definition.field] = document[definition.field]
            end
            if SC.Performance and type(SC.Performance.count) == "function" then
                SC.Performance.count("expedition.return.staged-subsystems-reused", reusedSubsystems)
            end
        end
    else
        outgoing, outgoingReason = stableCopy(document, documentDepthLimit(), documentEntryLimit(), "$")
    end
    recordRemoteSaveTime("copy-document", copyStarted)
    if outgoing == nil then
        return false, "outgoing save validation failed: " .. tostring(outgoingReason)
    end
    if remoteArrival and remoteArrival.durable then
        local transaction = remoteArrival
        if store ~= transaction.store or store.document ~= transaction.document then
            return false,"remote_arrival_document_changed"
        end
        -- Keep the acknowledged object and exact crew snapshots. Everything
        -- else comes from this fresh, fully validated save, including unrelated
        -- inventory transfers and subsystem state while cleanup is retrying.
        outgoing.expedition,outgoing.viewSlot = transaction.document.expedition,transaction.document.viewSlot
        for _,member in ipairs(transaction.members) do outgoing.companions[member.id] = member.raw end
        if SC.FolkSaves then SC.FolkSaves.pack(outgoing) end
        for _,key in ipairs(sortedKeys(transaction.document)) do transaction.document[key] = nil end
        for key,value in pairs(outgoing) do transaction.document[key] = value end
        lastDocument = transaction.document
        notifySaved()
        return true,transaction.document
    end
    if not arrival then excludeHandoverRecords(outgoing) end
    local saved, reason = assignSaveDocument(store, outgoing, priorDocument)
    if not saved then return false, reason end
    -- Native acknowledgement settles a staged arrival. A failed flush can
    -- restage the world before acknowledgement without capturing add-on data.
    if not arrival then notifySaved() end
    return true, outgoing, store
end

function persistence.save(player)
    local saved, document = saveWorld()
    return saved, document
end

local function copyInventoryNode(source, context, depth)
    if type(source) ~= "table" or type(source.type) ~= "string" or source.type == "" then
        return nil, "invalid inventory node"
    end
    if context.seen[source] then return nil, "cyclic inventory save node" end
    if depth > context.maxDepth then return nil, "saved inventory exceeds the depth limit" end
    context.seen[source] = true
    context.count = context.count + 1
    if context.count > context.maximum then return nil, "saved inventory exceeds the item limit" end
    local id = type(source.id) == "string" and text(source.id, "", 48)
        or "i" .. tostring(context.count)
    if id == "" or context.ids[id] then return nil, "duplicate or empty inventory node id" end
    context.ids[id] = true
    local clean = { id = id, type = text(source.type, "", 128) }
    if source.nativeAnimal ~= nil then
        if not nativeAnimals.getters[source.type]
            or source.children ~= nil and (type(source.children) ~= "table" or hasEntries(source.children))
            or source.weaponParts ~= nil and (type(source.weaponParts) ~= "table" or hasEntries(source.weaponParts)) then
            return nil, "native animal payload is not a standalone animal item"
        end
        if not nativeAnimals.validId(source.nativeAnimalId) then return nil, "invalid native animal identity" end
        local chunks, reason = nativeAnimals.copyChunks(source.nativeAnimal)
        if not chunks then return nil, reason end
        clean.nativeAnimal, clean.nativeAnimalId = chunks, source.nativeAnimalId
    elseif source.nativeAnimalId ~= nil then
        return nil, "native animal identity has no payload"
    end
    if context.preserveNativeIds or clean.nativeAnimalId ~= nil then
        local nativeId = clean.nativeAnimalId
        if context.preserveNativeIds then nativeId = finite(source.nativeId, nil) end
        if not nativeAnimals.validId(nativeId) or context.nativeIds[nativeId]
            or clean.nativeAnimalId ~= nil and clean.nativeAnimalId ~= nativeId then
            return nil, "missing, conflicting or duplicate saved native item identity"
        end
        context.nativeIds[nativeId] = true
        if context.preserveNativeIds then clean.nativeId = nativeId end
    end
    if source.favorite ~= nil then clean.favorite = source.favorite == true end
    local copyReason
    clean.personal, copyReason = stableCopy(source.personal, 4, 64,
        "$.inventory[].personal")
    if copyReason ~= nil then return nil, copyReason end
    clean.modData, copyReason = stableCopy(source.modData, 5,
        SC.Config.get("persistenceMaxItemModDataEntries"),
        "$.inventory[].modData")
    if copyReason ~= nil then return nil, copyReason end
    if clean.nativeAnimal then
        clean.children, clean.weaponParts = {}, {}
        context.seen[source] = nil
        return clean
    end
    if source.customNameRaw ~= nil and (source.customNameRaw ~= true or source.customName == nil) then
        return nil, "invalid custom item title format"
    end
    if source.customName ~= nil then
        if type(source.customName) ~= "string" or #source.customName > 1024
            or type(source.customNameFlag) ~= "boolean" then return nil, "invalid custom item title" end
        clean.customName, clean.customNameFlag = source.customName, source.customNameFlag
        clean.customNameRaw = source.customNameRaw
    end
    local writingReason
    clean.writing, writingReason = copyWriting(source.writing)
    if writingReason then return nil, writingReason end
    if source.condition ~= nil then clean.condition = math.floor(finite(source.condition, 0)) end
    clean.scalar, copyReason = stableCopy(source.scalar, 3, 64,
        "$.inventory[].scalar")
    if copyReason ~= nil then return nil, copyReason end
    clean.drainable, copyReason = stableCopy(source.drainable, 3, 16,
        "$.inventory[].drainable")
    if copyReason ~= nil then return nil, copyReason end
    clean.firearm, copyReason = stableCopy(source.firearm, 3, 64,
        "$.inventory[].firearm")
    if copyReason ~= nil then return nil, copyReason end
    clean.magazine, copyReason = stableCopy(source.magazine, 3, 64,
        "$.inventory[].magazine")
    if copyReason ~= nil then return nil, copyReason end
    clean.key, copyReason = stableCopy(source.key, 2, 8,
        "$.inventory[].key")
    if copyReason ~= nil then return nil, copyReason end
    clean.food, copyReason = stableCopy(source.food, 3, 64,
        "$.inventory[].food")
    if copyReason ~= nil then return nil, copyReason end
    clean.radio, copyReason = stableCopy(source.radio, 4, 256,
        "$.inventory[].radio")
    if copyReason ~= nil then return nil, copyReason end
    clean.fluid, copyReason = stableCopy(source.fluid, 4, 128,
        "$.inventory[].fluid")
    if copyReason ~= nil then return nil, copyReason end
    clean.visual, copyReason = stableCopy(source.visual, 5, 512,
        "$.inventory[].visual")
    if copyReason ~= nil then return nil, copyReason end
    clean.children = {}
    for _, child in ipairs(type(source.children) == "table" and source.children or {}) do
        local copied, reason = copyInventoryNode(child, context, depth + 1)
        if not copied then return nil, reason end
        clean.children[#clean.children + 1] = copied
    end
    clean.weaponParts = {}
    for _, part in ipairs(type(source.weaponParts) == "table" and source.weaponParts or {}) do
        local copied, reason = copyInventoryNode(part, context, depth + 1)
        if not copied then return nil, reason end
        if copied.nativeAnimal then return nil, "native animal payload is not a weapon part" end
        if #copied.children > 0 or #copied.weaponParts > 0 then
            return nil, "weapon part save node cannot contain nested items"
        end
        clean.weaponParts[#clean.weaponParts + 1] = copied
    end
    context.seen[source] = nil
    return clean
end

function nativeAnimals.archiveLegacyNodes(items, archive, archivedIds)
    for index = #items, 1, -1 do
        local item = items[index]
        if nativeAnimals.isLegacyShell(item) then
            if #item.children > 0 or #item.weaponParts > 0 then return false end
            archive[#archive + 1], archivedIds[item.id] = item, true
            table.remove(items, index)
        elseif not nativeAnimals.archiveLegacyNodes(item.children, archive, archivedIds)
            or not nativeAnimals.archiveLegacyNodes(item.weaponParts, archive, archivedIds) then
            return false
        end
    end
    return true
end

function nativeAnimals.copyArchive(source, maximum)
    if source == nil then return {} end
    if type(source) ~= "table" then return nil end
    local context = { count = 0, maximum = maximum, maxDepth = 1, seen = {}, ids = {} }
    local archive = {}
    for index, item in pairs(source) do
        if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > maximum
            or type(item) ~= "table" or not nativeAnimals.isLegacyShell(item) then return nil end
        local copied = copyInventoryNode(item, context, 1)
        if not copied then return nil end
        if item.nativeId ~= nil then
            if not nativeAnimals.validId(item.nativeId) then return nil end
            copied.nativeId = item.nativeId
        end
        archive[index] = copied
    end
    for index = 1, context.count do if archive[index] == nil then return nil end end
    return archive
end

local function normalizeInventorySnapshot(source, detached)
    if type(source) == "table" and source.preserveNativeIds ~= nil
        and (type(source.preserveNativeIds) ~= "boolean" or source.schema ~= 2) then
        return nil,"invalid native item identity policy"
    end
    local context = {
        count = 0,
        maximum = SC.Config.get("persistenceMaxInventoryItems"),
        maxDepth = SC.Config.get("persistenceMaxInventoryDepth"),
        ids = {}, seen = {},
        preserveNativeIds = type(source) == "table" and source.preserveNativeIds == true,
        nativeIds = {},
    }
    local rootsSource, equipmentSource, legacy
    if type(source) == "table" and source.schema == 2 then
        if source.complete ~= true or type(source.roots) ~= "table" then
            return nil, "inventory snapshot is incomplete"
        end
        rootsSource = source.roots
        equipmentSource = type(source.equipment) == "table" and source.equipment or {}
    elseif type(source) == "table" then
        -- Schema 1 stored a flat root list.  It remains readable, but its
        -- limitations are not propagated after the next successful save.
        rootsSource = source
        equipmentSource = {}
        legacy = true
    else
        rootsSource, equipmentSource, legacy = {}, {}, true
    end
    local result = {
        schema = 2, complete = true, roots = {},
        equipment = { worn = {}, attached = {} }, legacy = legacy == true,
        preserveNativeIds = context.preserveNativeIds and true or nil,
    }
    for _, node in ipairs(rootsSource) do
        local copied, reason = copyInventoryNode(node, context, 1)
        if not copied then return nil, reason end
        result.roots[#result.roots + 1] = copied
    end
    if type(source) == "table" and source.schema == 2
        and source.count ~= nil and math.floor(finite(source.count, -1)) ~= context.count then
        return nil, "inventory snapshot item count does not match its tree"
    end
    if type(equipmentSource.primary) == "string" then
        result.equipment.primary = text(equipmentSource.primary, "", 48)
    end
    if type(equipmentSource.secondary) == "string" then
        result.equipment.secondary = text(equipmentSource.secondary, "", 48)
    end
    for _, worn in ipairs(type(equipmentSource.worn) == "table" and equipmentSource.worn or {}) do
        if type(worn) ~= "table" or type(worn.id) ~= "string"
            or type(worn.location) ~= "string" then
            return nil, "invalid worn-item reference"
        end
        result.equipment.worn[#result.equipment.worn + 1] = {
            id = text(worn.id, "", 48), location = text(worn.location, "", 96),
        }
    end
    for _, attached in ipairs(type(equipmentSource.attached) == "table"
        and equipmentSource.attached or {}) do
        if type(attached) ~= "table" or type(attached.id) ~= "string"
            or type(attached.location) ~= "string" then
            return nil, "invalid attached-item reference"
        end
        local row = { id = text(attached.id, "", 48), location = text(attached.location, "", 96) }
        local hotbar = attached.radioHotbar
        if hotbar ~= nil then
            local index = type(hotbar) == "table" and finite(hotbar.index,-1) or -1
            if index < 1 or index > 128 or index ~= math.floor(index)
                or type(hotbar.type) ~= "string" or #hotbar.type == 0 or #hotbar.type > 96
                or type(hotbar.model) ~= "string" or hotbar.model ~= row.location then
                return nil, "invalid radio hotbar reference"
            end
            row.radioHotbar = {index=index, type=hotbar.type, model=hotbar.model}
        end
        result.equipment.attached[#result.equipment.attached + 1] = row
    end
    local function validReference(value)
        return value == nil or (value ~= "" and context.ids[value] == true)
    end
    if not validReference(result.equipment.primary)
        or not validReference(result.equipment.secondary) then
        return nil, "hand-item reference is missing from inventory"
    end
    for _, worn in ipairs(result.equipment.worn) do
        if worn.location == "" or not validReference(worn.id) then
            return nil, "worn-item reference is missing from inventory"
        end
    end
    for _, attached in ipairs(result.equipment.attached) do
        if attached.location == "" or not validReference(attached.id) then
            return nil, "attached-item reference is missing from inventory"
        end
    end
    result.count = context.count
    local savedArchive
    if type(source) == "table" then savedArchive = source.quarantinedAnimals end
    if detached then
        if savedArchive ~= nil then return nil, "detached inventory cannot carry quarantined items" end
    else
        local archived = nativeAnimals.copyArchive(savedArchive, context.maximum)
        if not archived then return nil, "invalid quarantined animal inventory" end
        local archivedIds, priorCount = {}, #archived
        if not nativeAnimals.archiveLegacyNodes(result.roots, archived, archivedIds)
            or #archived > context.maximum then return nil, "legacy animal inventory could not be quarantined" end
        for index = 1, priorCount do
            if archivedIds[archived[index].id] then return nil, "duplicate quarantined animal inventory node" end
        end
        if #archived > 0 then result.quarantinedAnimals = archived end
        result.count = context.count - (#archived - priorCount)
        local equipment = result.equipment
        if archivedIds[equipment.primary] then equipment.primary = nil end
        if archivedIds[equipment.secondary] then equipment.secondary = nil end
        for _, equipped in ipairs({ equipment.worn, equipment.attached }) do
            for index = #equipped, 1, -1 do
                if archivedIds[equipped[index].id] then table.remove(equipped, index) end
            end
        end
    end
    return result
end

function persistence.validateDetachedItem(source)
    local snapshot, reason = normalizeInventorySnapshot(source, true)
    if snapshot == nil then return nil, reason end
    if #snapshot.roots ~= 1 then
        return nil, "detached recovery must contain exactly one root item"
    end
    return snapshot
end

local function containsOnlyIgnoredState(value, depth, budget, ignoredKeys)
    if type(value) ~= "table" or depth > 20 or budget.count <= 0 then return false end
    budget.count = budget.count - 1
    for childKey, child in pairs(value) do
        if ignoredKeys[childKey] ~= true then
            if type(child) ~= "table"
                or not containsOnlyIgnoredState(child, depth + 1, budget, ignoredKeys) then
                return false
            end
        end
    end
    return true
end

local function detachedEquivalent(left, right, depth, budget, key, ignoredKeys)
    if ignoredKeys[key] == true then return true end
    if type(left) ~= type(right) then
        if left == nil and type(right) == "table" then
            return containsOnlyIgnoredState(right, depth + 1, budget, ignoredKeys)
        end
        if right == nil and type(left) == "table" then
            return containsOnlyIgnoredState(left, depth + 1, budget, ignoredKeys)
        end
        return false
    end
    if type(left) == "number" then return math.abs(left - right) <= 0.0001 end
    if type(left) ~= "table" then return left == right end
    if depth > 20 or budget.count <= 0 then return false end
    budget.count = budget.count - 1
    for childKey, value in pairs(left) do
        if ignoredKeys[childKey] ~= true
            and not detachedEquivalent(value, right[childKey], depth + 1, budget,
                childKey, ignoredKeys) then
            return false
        end
    end
    for childKey in pairs(right) do
        if ignoredKeys[childKey] ~= true and left[childKey] == nil
            and not (type(right[childKey]) == "table"
                and containsOnlyIgnoredState(right[childKey], depth + 1,
                    budget, ignoredKeys)) then return false end
    end
    return true
end

-- A successful setter call is not enough proof for native inventory state: a
-- modded item may reject a value without throwing. Recapture the finished item
-- and compare it with the durable snapshot before recovery may be committed.
local function verifyDetachedItem(item, source, markerKeys, reconstructed)
    local expected, expectedReason = persistence.validateDetachedItem(source)
    if expected == nil then return false, expectedReason end
    local ignored = detachedIgnoredKeys(markerKeys)
    if ignored == nil then return false, "detached recovery marker contract is invalid" end
    local entry = expected.roots[1]
    if reconstructed and entry.nativeAnimal then
        -- Decode and insertion already verified the exact native object. Its
        -- live animal state can re-encode differently after loading. Verify
        -- only the independently restored Lua overlay on that same object.
        local read, data = invoke(item, "getModData")
        if not read or type(data) ~= "table" then return false, "decoded animal modData is unavailable" end
        local budget = { count = 65536 }
        for key, expectedValue in pairs(entry.modData or {}) do
            if not ignored[key] then
                local actualValue, copyReason = stableCopy(data[key], 4,
                    SC.Config.get("persistenceMaxItemModDataEntries"),
                    "$.inventory[].modData." .. tostring(key), true)
                if copyReason or not detachedEquivalent(expectedValue, actualValue, 0, budget, key, ignored) then
                    return false, copyReason or "decoded animal modData differs at " .. tostring(key)
                end
            end
        end
        if entry.personal then
            local personal = SC.PersonalItems and SC.PersonalItems.personalRecord(item)
            if not detachedEquivalent(entry.personal, personal, 0, budget, nil, ignored) then
                return false, "decoded animal personal marker differs from its snapshot"
            end
        end
        if entry.favorite ~= nil then
            local checked, favorite = invoke(item, "isFavorite")
            if not checked or (favorite == true) ~= entry.favorite then
                return false, "decoded animal favourite differs from its snapshot"
            end
        end
        return true
    end
    local actual, actualReason = persistence.captureDetachedItem(item, expected)
    if actual == nil then return false, actualReason end
    actual, actualReason = persistence.validateDetachedItem(actual)
    if actual == nil then return false, actualReason end
    local actualEntry = actual.roots[1]
    itemTitles.matchDetachedName(item, entry, actualEntry)
    -- Weapon parts cannot be Food, and need only reconcile the name format flag.
    for index, part in ipairs(entry.weaponParts) do
        itemTitles.matchDetachedName(nil, part, actualEntry.weaponParts[index])
    end
    if not detachedEquivalent(expected, actual, 0, { count = 65536 }, nil, ignored) then
        return false, "restored detached item state does not match its snapshot"
    end
    return true
end

function persistence.verifyDetachedItem(item, source, markerKeys)
    return verifyDetachedItem(item, source, markerKeys, false)
end

local function validateRecord(id, source, merchantId)
    if not SC.Registry.isValidId(id) or type(source) ~= "table" or source.id ~= id
        or source.merchantId ~= merchantId or type(source.identity) ~= "table" then
        return nil, "invalid companion save record"
    end
    if not rescueData.valid(source) then return nil, "invalid rescue injury record" end
    local personSource = source.personStayUntil ~= nil and SC.Registry.savedProvenance(source.source, source.key) or nil
    local formerBandit = SC.BanditCaptivity and SC.BanditCaptivity.savedFacts(source.formerBandit)
    local sendAway, turning
    if SC.CompanionLife then
        sendAway = SC.CompanionLife.copyDeparture(source.sendAway, source.source, source.key)
        turning = SC.CompanionLife.copyTurning(source.turning, source.source, source.key)
        if source.sendAway ~= nil and (not sendAway or source.vehicle ~= nil or source.factionId ~= nil)
            or source.turning ~= nil and (not turning or source.recruited ~= true or source.vehicle ~= nil)
            or sendAway and turning then return nil, "invalid companion lifecycle receipt" end
    end
    local escort = source.escort ~= nil and SC.PeopleEscort
        and SC.PeopleEscort.copySaved(source.escort, source.source, source.key) or nil
    if source.escort ~= nil and (not escort or source.recruited ~= true or source.factionId ~= nil
        or not personSource or sendAway or turning) then
        return nil, "invalid escort receipt"
    end
    local standoff = source.standoff ~= nil and SC.AddonStandoff
        and SC.AddonStandoff.copySaved(source.standoff, source.source, source.id) or nil
    if source.standoff ~= nil and (not standoff or source.recruited == true or source.factionId ~= nil
        or not personSource or escort or sendAway or turning) then
        return nil, "invalid standoff receipt"
    end
    if (source.formerBandit ~= nil and (not formerBandit or source.factionId ~= nil))
        or (source.householdRefugee ~= nil and (source.householdRefugee ~= true
            or source.recruited == true or source.factionId ~= nil or formerBandit ~= nil))
        or (source.recruited ~= true and type(source.factionId) ~= "string" and source.householdRefugee ~= true
            and merchantId == nil and not sendAway and (not formerBandit or formerBandit.joined == true)
            and not (SC.PeopleStrangers and SC.PeopleStrangers.is(source)
                and personSource)) then
        return nil, "invalid companion save record"
    end
    if source.personStayUntil ~= nil and (not SC.StableValue.isFinite(source.personStayUntil)
        or source.personStayUntil < 0 or not personSource or source.factionId ~= nil) then
        return nil, "invalid stranger stay"
    end
    if source.personPost ~= nil and (not personSource or source.recruited ~= false
        or source.personLeaving or standoff or not SC.StableValue.copyMovePost(source.personPost)) then
        return nil, "invalid stranger post"
    end
    if source.personRecruitGuarded ~= nil and (source.personStayUntil == nil
        or type(source.personRecruitGuarded) ~= "boolean") then
        return nil, "invalid stranger recruitment policy"
    end
    -- lf.people.leave: walking away until unseen, across a reload.
    if source.personLeaving ~= nil and (source.personStayUntil == nil or source.personLeaving ~= true) then
        return nil, "invalid stranger departure"
    end
    for _, field in ipairs({ "personGreeting", "personRefusal" }) do
        local topic = source[field]
        if topic ~= nil and (source.personStayUntil == nil or not SC.StableValue.isAddonKind(topic)
            or topic:sub(1, #source.source + 1) ~= source.source .. ":") then
            return nil, "invalid stranger voice topic"
        end
    end
    if source.lootReturnPending ~= nil and type(source.lootReturnPending) ~= "boolean" then
        return nil, "invalid loot delivery obligation"
    end
    if source.lootReturnRetryAt ~= nil and (finite(source.lootReturnRetryAt, nil) == nil
        or type(source.lootReturnRetryAt) ~= "number" or source.lootReturnRetryAt < 0
        or source.lootReturnRetryAt > 9007199254740991) then return nil, "invalid loot delivery retry" end
    if source.restorePrimaryOnly ~= nil and type(source.restorePrimaryOnly) ~= "boolean" then
        return nil, "invalid primary-area restoration policy"
    end
    if source.pickupNativeIds ~= nil and (type(source.pickupNativeIds) ~= "boolean"
        or source.pickupNativeIds == true and (type(source.inventory) ~= "table"
            or source.inventory.preserveNativeIds ~= true)) then return nil,"invalid pickup inventory identity policy" end
    if source.restorePrimaryOnly == true and source.vehicle ~= nil then
        return nil, "primary-area restoration requires an on-foot snapshot"
    end
    if source.restorePrimaryOnly == true and (type(source.inventory) ~= "table"
        or source.inventory.preserveNativeIds ~= true) then
        return nil, "primary-area snapshot lacks exact native item identities"
    end
    local restoreCamp
    if source.restoreCamp ~= nil then
        restoreCamp = copyRestoreCamp(source.restoreCamp)
        if not restoreCamp or source.recruited ~= true or source.restorePrimaryOnly ~= true
            or type(source.position) ~= "table" or not atRestoreCamp(source.position, restoreCamp) then
            return nil, "invalid marked camp restoration area"
        end
    end
    if type(source.order) == "table" and source.order.commandSerial ~= nil then
        local serial = source.order.commandSerial
        if type(serial) ~= "number" or serial ~= math.floor(serial) or serial < 0 or serial > 10000000 then
            return nil,"invalid saved command serial"
        end
    end
    if type(source.order) == "table" and source.order.guardSide ~= nil
        and (not SC.GuardPost or not SC.GuardPost.copySide(source.order.guardSide)) then
        return nil, "invalid saved guard side"
    end
    if source.vehicle == nil then
        if type(source.position) ~= "table" or finite(source.position.x, nil) == nil
            or finite(source.position.y, nil) == nil or finite(source.position.z, nil) == nil then
            return nil, "save record has no valid position"
        end
    end
    local sourceWithoutInventory = {}
    for key, value in pairs(source) do
        if key ~= "inventory" and key ~= "nickname" and key ~= "nicknameMeta" and key ~= "restoreCamp"
            and key ~= "speechColorKey" and key ~= "folk" and key ~= "folkFacts"
            and key ~= "formerBandit" then
            sourceWithoutInventory[key] = value
        end
    end
    if source.nickname ~= nil then
        local normalized = SC.Names and type(SC.Names.normalizeRecord) == "function"
            and SC.Names.normalizeRecord(source.nickname) or nil
        if normalized then
            sourceWithoutInventory.nickname = normalized
        elseif SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("nickname", id,
                "invalid saved nickname dropped", nil)
        end
    end
    if source.nicknameMeta ~= nil then
        local normalized = SC.Names and type(SC.Names.normalizeMeta) == "function"
            and SC.Names.normalizeMeta(source.nicknameMeta) or nil
        if normalized then
            sourceWithoutInventory.nicknameMeta = normalized
        elseif SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("nickname", id,
                "invalid saved nickname metadata dropped", nil)
        end
    end
    -- Normalize this optional ledger independently so invalid book rows
    -- cannot prevent the companion and their inventory from being restored.
    sourceWithoutInventory.readingPages = nil
    sourceWithoutInventory.fitnessSnapshot = nil
    sourceWithoutInventory.bodyVisuals = nil
    sourceWithoutInventory.source = nil
    sourceWithoutInventory.key = nil
    sourceWithoutInventory.addonAdjustments = nil
    sourceWithoutInventory.patientCare = nil
    sourceWithoutInventory.patientBed = nil
    -- A refugee's leaving hour is optional. A bad one is dropped, and the
    -- refugee gets a fresh three days when next seen.
    sourceWithoutInventory.refugeeLeaveHour = nil
    local clean, copyReason = stableCopy(sourceWithoutInventory, 12, 65536,
        "$.records[" .. tostring(id) .. "]")
    if copyReason ~= nil then return nil, copyReason end
    clean.readingPages = persistence.copyReadingPages(source.readingPages)
    clean.fitnessSnapshot = normalizeFitnessSnapshot(source.fitnessSnapshot)
    clean.addonAdjustments = persistence.copyAdjustmentLedger(source.addonAdjustments)
    clean.patientCare = SC.PatientCare and SC.PatientCare.copy(source) or nil
    clean.patientBed = SC.Rescue and SC.Rescue.savedBed and SC.Rescue.savedBed(source) or nil
    if source.source ~= nil or source.key ~= nil then
        clean.source, clean.key = SC.Registry.savedProvenance(source.source, source.key)
    end
    clean.sendAway, clean.turning, clean.escort, clean.standoff = sendAway, turning, escort, standoff
    if source.addonBody ~= nil and SC.AddonBody then
        local body = SC.AddonBody.validateSaved(source.addonBody)
        if not body then return nil, "invalid saved add-on body" end
        clean.addonBody = body
    end
    if source.bodyVisuals ~= nil then
        if not SC.PeopleSetup then return nil, "native body visual setup unavailable" end
        local visuals, invalid = SC.PeopleSetup.validateBodyVisuals(source.bodyVisuals)
        if invalid then return nil, "invalid saved body visuals" end
        clean.bodyVisuals = visuals
    end
    clean.speechColorKey = SC.SpeechColors.normalize(source.speechColorKey)
    clean.formerBandit = formerBandit
    local leaveHour = finite(source.refugeeLeaveHour, nil)
    clean.refugeeLeaveHour = source.householdRefugee == true and leaveHour and leaveHour >= 0 and leaveHour or nil
    if SC.FolkIdentity then
        clean.folk = SC.FolkIdentity.savedId(source.folk)
        clean.folkFacts = SC.FolkIdentity.savedFacts(clean.folk, source.folkFacts)
    end
    local inventory, inventoryReason = normalizeInventorySnapshot(source.inventory)
    if inventory == nil then return nil, inventoryReason end
    clean.id = id
    clean.recruited = source.recruited == true
    clean.factionId = type(source.factionId) == "string" and text(source.factionId, "", 96) or nil
    clean.factionRole = type(source.factionRole) == "string" and text(source.factionRole, "", 32) or nil
    clean.factionLeader = source.factionLeader == true
    clean.restoreCamp = restoreCamp
    clean.inventory = inventory
    if source.productionAction ~= nil then
        local action = source.productionAction
        if type(action) ~= "table" or action.kind ~= "saw_logs"
            or type(action.orderId) ~= "string"
            or string.sub(action.orderId, 1, 17) ~= "production-order:"
            or finite(action.beforeCount, nil) == nil
            or (action.beforeIds ~= nil and (type(action.beforeIds) ~= "string"
                or #action.beforeIds > 32768)) then
            return nil, "invalid production action receipt"
        end
        clean.productionAction = {
            kind = "saw_logs", orderId = text(action.orderId, "", 96),
            logKey = type(action.logKey) == "string" and text(action.logKey, "", 128) or nil,
            beforeCount = math.max(0, math.min(256,
                math.floor(finite(action.beforeCount, 0)))),
            beforeIds = type(action.beforeIds) == "string" and action.beforeIds or nil,
            startedAt = math.max(0, finite(action.startedAt, 0)),
        }
    end
    clean.skills, copyReason = copyList(clean.skills, 128,
        "$.records[" .. tostring(id) .. "].skills")
    if copyReason ~= nil then return nil, copyReason end
    if source.knownRecipes ~= nil then
        local valid, count = SC.StableValue.denseArray(source.knownRecipes, "knownRecipes",
            function(_, reason) return false, reason end, 2048)
        if not valid then return nil, count end
        local seen = {}
        for _, name in ipairs(source.knownRecipes) do
            if type(name) ~= "string" or #name == 0 or #name > 192
                or name:find("%c") or seen[name] then return nil, "invalid saved recipe name" end
            seen[name] = true
        end
    end
    return rescueData.post(clean)
end

function persistence.validateMerchantRecord(source, merchantId)
    if type(source) ~= "table" or type(merchantId) ~= "string" or merchantId == ""
        or source.recruited == true or source.factionId ~= nil or source.householdRefugee ~= nil
        or source.formerBandit ~= nil or type(source.inventory) ~= "table"
        or source.inventory.preserveNativeIds ~= true then
        return nil, "invalid merchant snapshot"
    end
    return validateRecord(source.id, source, merchantId)
end

-- Older saves can contain a fabricated whole-group Knox infection. The old
-- scratch restore rolled an infection; later, the one-argument SetBitten(false)
-- marked every restored body part infected. Repair only a full, wound-free
-- cohort written before part-level Knox flags were saved. For recent saves,
-- require two newly infected companions with the same infection age: that is
-- the signature of a single load/update, not independent zombie encounters.
local function repairLegacyKnoxCohort(document)
    if type(document) ~= "table" then return 0 end
    local records, suspicious = {}, {}
    local allLegacyRecent, oldPartCodec = true, true
    local recentOnsets = {}
    for _, bucketName in ipairs({ "companions", "factionActors" }) do
        local bucket = document[bucketName]
        if type(bucket) == "table" then
            for id, record in pairs(bucket) do
                if type(id) == "string" and type(record) == "table"
                    and type(record.identity) == "table"
                    and type(record.vitals) == "table" then
                    records[#records + 1] = record
                    local vitals = record.vitals
                    local legacy = record.identity.appearance == nil
                    local recent = finite(vitals.infectionTime, -1) >= 0
                        and finite(vitals.infectionTime, -1) <= 0.05
                        and finite(vitals.apparentInfection, 100) >= 0
                        and finite(vitals.apparentInfection, 100) <= 15
                    if not legacy or not recent then allLegacyRecent = false end
                    local woundEvidence = false
                    for _, part in ipairs(type(vitals.parts) == "table"
                        and vitals.parts or {}) do
                        if type(part) == "table" and part.knoxInfected ~= nil then
                            oldPartCodec = false
                        end
                        if type(part) == "table" and (part.bitten == true
                            or part.scratched == true or part.cut == true
                            or part.deepWound == true
                            or finite(part.biteTime, 0) > 0
                            or finite(part.scratchTime, 0) > 0
                            or finite(part.cutTime, 0) > 0) then
                            woundEvidence = true
                            break
                        end
                    end
                    if vitals.infected == true and not woundEvidence then
                        suspicious[#suspicious + 1] = { id = id, record = record }
                        local elapsed = finite(vitals.infectionElapsedHours, -1)
                        if elapsed >= 0.1 and elapsed <= 2 then
                            recentOnsets[#recentOnsets + 1] = elapsed
                        end
                    end
                end
            end
        end
    end
    if #records < 2 or #suspicious ~= #records then return 0 end
    local synchronizedOnset = false
    for first = 1, #recentOnsets do
        for second = first + 1, #recentOnsets do
            if math.abs(recentOnsets[first] - recentOnsets[second]) <= 0.002 then
                synchronizedOnset = true
                break
            end
        end
        if synchronizedOnset then break end
    end
    if not oldPartCodec or (not allLegacyRecent and not synchronizedOnset) then
        return 0
    end

    local repairedIds = {}
    for _, entry in ipairs(suspicious) do
        local vitals = entry.record.vitals
        local parts = type(vitals.parts) == "table" and vitals.parts or {}
        local partCount, depletedParts = 0, 0
        for _, part in ipairs(parts) do
            if type(part) == "table" then
                partCount = partCount + 1
                if finite(part.health, 100) < 99 then
                    depletedParts = depletedParts + 1
                end
            end
        end
        -- The fabricated infection can drain nearly every body part before
        -- the player notices. Restore only that systemic pattern; isolated
        -- damage may be a real injury and stays as saved.
        if partCount >= 4 and depletedParts * 2 >= partCount then
            for _, part in ipairs(parts) do
                if type(part) == "table" then part.health = 100 end
            end
            vitals.overallHealth = 100
        end
        vitals.infected = false
        vitals.infectionTime = -1
        vitals.infectionElapsedHours = nil
        vitals.infectionMortalityDuration = -1
        vitals.apparentInfection = 0
        entry.record.knox = false
        repairedIds[entry.id] = true
    end

    local crisis = document.infectionCrisis
    if type(crisis) == "table" then
        if type(crisis.observations) == "table" then
            for id in pairs(repairedIds) do
                local observation = crisis.observations[id]
                if type(observation) == "table" then
                    observation.bites = 0
                    observation.infected = false
                    observation.infectionLevel = 0
                end
            end
        end
        local removedCrises, removedAny = {}, false
        if type(crisis.crises) == "table" then
            for crisisId, value in pairs(crisis.crises) do
                if type(value) == "table" and repairedIds[value.subjectId] then
                    removedCrises[crisisId] = true
                    removedAny = true
                    crisis.crises[crisisId] = nil
                end
            end
        end
        if type(crisis.history) == "table" and removedAny then
            local kept = {}
            for _, value in ipairs(crisis.history) do
                if type(value) ~= "table"
                    or (not repairedIds[value.subjectId]
                        and not removedCrises[value.crisisId]) then
                    kept[#kept + 1] = value
                end
            end
            crisis.history = kept
        end
    end
    return #suspicious
end
persistence._repairLegacyKnoxCohortForTests = repairLegacyKnoxCohort

local function applyFluid(item, saved)
    if type(saved) ~= "table" then return true end
    local fluidOk, fluid = invoke(item, "getFluidContainer")
    if not fluidOk or fluid == nil then return false, "saved fluid container is unavailable" end
    if not invoke(fluid, "Empty") then return false, "fluid container could not be emptied" end
    local expected = 0
    for _, entry in ipairs(type(saved.fluids) == "table" and saved.fluids or {}) do
        local amount = math.max(0, finite(entry.amount, 0))
        if type(entry.type) ~= "string" or entry.type == "" then
            return false, "saved fluid type is invalid"
        end
        if amount > 0 then
            local called = invoke(fluid, "addFluid", entry.type, amount)
            if not called then return false, "saved fluid could not be restored: " .. entry.type end
            expected = expected + amount
        end
    end
    local amountOk, actual = invoke(fluid, "getAmount")
    if amountOk and math.abs(finite(actual, 0) - expected) > 0.001 then
        return false, "restored fluid amount did not verify"
    end
    return true
end

local function applyItemVisual(item, saved)
    if type(saved) ~= "table" then return true end
    local visualOk, visual = invoke(item, "getVisual")
    if not visualOk or visual == nil then
        return false, "saved clothing visual API is unavailable"
    end
    for _, field in ipairs({
        { "baseTexture", "setBaseTexture", "integer" },
        { "textureChoice", "setTextureChoice", "integer" },
        { "hue", "setHue", "number" },
        { "decal", "setDecal", "text" },
        { "alternateModelName", "setAlternateModelName", "text" },
    }) do
        local value = saved[field[1]]
        if value ~= nil then
            if field[3] == "integer" then value = math.floor(finite(value, 0))
            elseif field[3] == "number" then value = finite(value, 0)
            else value = tostring(value) end
            if not invoke(visual, field[2], value) then
                return false, "saved clothing style could not be restored: " .. field[1]
            end
        end
    end
    if type(saved.tint) == "table" then
        local tint, tintReason = immutableColor(saved.tint)
        if tint == nil then return false, tintReason end
        if not invoke(visual, "setTint", tint) then
            return false, "saved clothing tint could not be restored"
        end
    end

    local parts = type(saved.parts) == "table" and saved.parts or {}
    local enum = type(_G) == "table" and rawget(_G, "BloodBodyPartType") or nil
    if #parts > 0 and enum == nil then
        return false, "saved clothing body-part API is unavailable"
    end
    for _, entry in ipairs(parts) do
        local index = math.floor(finite(entry.index, -1))
        local partOk, part = staticInvoke(enum, "FromIndex", index)
        if not partOk or part == nil then return false, "saved clothing body part is unavailable" end
        if type(entry.patch) == "table" then
            if not invoke(item, "addPatchForSync", index,
                math.max(1, math.floor(finite(entry.patch.tailorLevel, 1))),
                math.max(0, math.floor(finite(entry.patch.fabricType, 0))),
                entry.patch.hadHole == true) then
                return false, "saved clothing protection patch could not be restored"
            end
        end
        if finite(entry.hole, 0) > 0 and not invoke(visual, "setHole", part) then
            return false, "saved clothing hole could not be restored"
        end
        if finite(entry.basicPatch, 0) > 0 then invoke(visual, "setBasicPatch", part) end
        if finite(entry.denimPatch, 0) > 0 then invoke(visual, "setDenimPatch", part) end
        if finite(entry.leatherPatch, 0) > 0 then invoke(visual, "setLeatherPatch", part) end
        if entry.blood ~= nil then invoke(visual, "setBlood", part, finite(entry.blood, 0)) end
        if entry.dirt ~= nil then invoke(visual, "setDirt", part, finite(entry.dirt, 0)) end
    end
    invoke(item, "synchWithVisual")
    return true
end
persistence._applyItemVisualForTests = applyItemVisual

local function applyRadioState(item, saved)
    if saved == nil then return true end
    if type(saved) ~= "table" or not isItemClass(item, "Radio")
        or type(saved.hasBattery) ~= "boolean" or type(saved.on) ~= "boolean"
        or type(saved.presets) ~= "table" then
        return false, "saved radio state targets an invalid item"
    end
    local power = finite(saved.power, nil)
    local channel = finite(saved.channel, nil)
    local volume = finite(saved.volume, nil)
    if power == nil or power < 0 or power > 1
        or channel == nil or channel ~= math.floor(channel)
        or volume == nil or volume < 0 or volume > 1 then
        return false, "saved radio power, channel or volume is invalid"
    end
    local dataOk, data = invoke(item, "getDeviceData")
    if not dataOk or data == nil then return false, "native radio data is unavailable" end
    local presetsOk, presets = invoke(data, "getDevicePresets")
    local maxOk, maximum = invoke(presets, "getMaxPresets")
    maximum = maxOk and math.floor(finite(maximum, -1)) or -1
    if not presetsOk or presets == nil or maximum < 0
        or #saved.presets > maximum then
        return false, "saved radio presets exceed the native device capacity"
    end
    for _, entry in ipairs(saved.presets) do
        if type(entry) ~= "table" or type(entry.name) ~= "string"
            or #entry.name > 64 or finite(entry.frequency, nil) == nil
            or entry.frequency ~= math.floor(entry.frequency) then
            return false, "saved radio preset is invalid"
        end
    end
    -- Inventory radios can have no world square during restore. The live
    -- toggle checks grid power even when switching the device off.
    if not invoke(data, "setTurnedOnRaw", false)
        or not invoke(data, "setHasBattery", saved.hasBattery)
        or not invoke(data, "setPower", power)
        or not invoke(presets, "clearPresets") then
        return false, "native radio state could not be initialized"
    end
    for _, entry in ipairs(saved.presets) do
        if not invoke(presets, "addPreset", entry.name, entry.frequency) then
            return false, "native radio preset could not be restored"
        end
    end
    if not invoke(data, "setChannel", channel)
        or not invoke(data, "setDeviceVolume", volume)
        or not invoke(data, "setTurnedOnRaw", saved.on) then
        return false, "native radio settings could not be restored"
    end
    local batteryOk, battery = invoke(data, "getHasBattery")
    local powerOk, actualPower = invoke(data, "getPower")
    local channelOk, actualChannel = invoke(data, "getChannel")
    local onOk, actualOn = invoke(data, "getIsTurnedOn")
    local volumeOk, actualVolume = invoke(data, "getDeviceVolume")
    if not batteryOk or battery ~= saved.hasBattery
        or not powerOk or math.abs(finite(actualPower, -1) - power) > 0.001
        or not channelOk or actualChannel ~= channel
        or not onOk or actualOn ~= saved.on
        or not volumeOk or math.abs(finite(actualVolume, -1) - volume) > 0.001 then
        return false, "native radio state differs after restore"
    end
    return true
end

local function applyItemState(item, entry, restoredKeys, reservedModData)
    if entry.condition ~= nil and not invoke(item, "setCondition",
        math.floor(finite(entry.condition, 0))) then
        return false, "item condition could not be restored"
    end
    if entry.favorite ~= nil and not invoke(item, "setFavorite", entry.favorite == true) then
        return false, "item favourite state could not be restored"
    end
    if entry.writing ~= nil then
        local pagesOk, pages = invoke(item, "getCustomPages")
        if not pagesOk or not pages or not invoke(pages, "clear") then return false, "notebook pages could not be reset" end
        for _, page in ipairs(entry.writing.pages) do
            if not invoke(item, "addPage", page.number, page.text) then return false, "written page could not be restored" end
            local read, actual = invoke(item, "seePage", page.number)
            if not read or actual ~= page.text then return false, "written page restoration was not retained" end
        end
        if entry.writing.lockedBy ~= nil and not invoke(item, "setLockedBy", entry.writing.lockedBy) then
            return false, "notebook owner could not be restored"
        end
    end
    for _, field in ipairs(scalarItemFields) do
        local value, present = nil, false
        if type(entry.scalar) == "table" then
            value, present = entry.scalar[field.key], entry.scalar[field.key] ~= nil
        end
        if present then
            if field.kind == "boolean" then value = value == true
            elseif field.kind == "integer" then value = math.floor(finite(value, 0))
            else value = finite(value, 0) end
            if not invoke(item, field.setter, value) then
                return false, "item field could not be restored: " .. field.key
            end
        end
    end
    if type(entry.drainable) == "table" then
        if not isItemClass(item, "DrainableComboItem") then
            return false, "saved drainable state targets a non-drainable item"
        end
        for _, field in ipairs(drainableItemFields) do
            local value = entry.drainable[field.key]
            if value ~= nil and not invoke(item, field.setter, finite(value, 0)) then
                return false, "drainable field could not be restored: " .. field.key
            end
        end
    end
    if type(entry.key) == "table" and entry.key.id ~= nil then
        local keyId = math.floor(finite(entry.key.id, -1))
        if keyId < 0 or not invoke(item, "setKeyId", keyId) then
            return false, "native key identity could not be restored"
        end
    end
    for _, field in ipairs(foodItemFields) do
        local value, present = nil, false
        if type(entry.food) == "table" then
            value, present = entry.food[field.key], entry.food[field.key] ~= nil
        end
        if present then
            if field.kind == "boolean" then value = value == true
            elseif field.kind == "integer" then value = math.floor(finite(value, 0))
            else value = finite(value, 0) end
            if not invoke(item, field.setter, value) then
                return false, "food field could not be restored: " .. field.key
            end
        end
    end
    local restoredName
    if entry.customName ~= nil then
        restoredName = itemTitles.restoredName(item, entry)
        if not invoke(item, "setName", restoredName) then return false, "custom item title could not be restored" end
        if entry.customNameFlag and not invoke(item, "setCustomName", true) then
            return false, "custom item title flag could not be restored"
        end
    end
    if type(entry.modData) == "table" then
        local dataOk, data = invoke(item, "getModData")
        if not dataOk or type(data) ~= "table" then return false, "item modData is unavailable" end
        local copy, copyReason = stableCopy(entry.modData, 5,
            SC.Config.get("persistenceMaxItemModDataEntries"),
            "$.inventory[].modData")
        if copy == nil then return false, copyReason end
        for key, value in pairs(copy) do
            if type(reservedModData) ~= "table" or reservedModData[key] ~= true then
                data[key] = value
            end
        end
        -- The stock item factory may roll a fresh literature title.
        -- Reading an authored page must not mark that unrelated issue as read.
        if data.literatureTitle ~= nil and copy.literatureTitle == nil
            and type(copy.printMedia) == "table" and SC.Notes and SC.Notes.itemKey(item) then
            data.literatureTitle = nil
        end
    end
    if type(entry.firearm) == "table" then
        local firearm = entry.firearm
        if firearm.currentAmmo ~= nil then invoke(item, "setCurrentAmmoCount", math.floor(finite(firearm.currentAmmo, 0))) end
        if firearm.containsClip ~= nil then invoke(item, "setContainsClip", firearm.containsClip == true) end
        if firearm.roundChambered ~= nil then invoke(item, "setRoundChambered", firearm.roundChambered == true) end
        if firearm.jammed ~= nil then invoke(item, "setJammed", firearm.jammed == true) end
        if firearm.fireMode ~= nil then invoke(item, "setFireMode", tostring(firearm.fireMode)) end
    end
    if type(entry.magazine) == "table" and entry.magazine.currentAmmo ~= nil then
        invoke(item, "setCurrentAmmoCount", math.max(0, math.floor(finite(entry.magazine.currentAmmo, 0))))
    end
    local fluidApplied, fluidReason = applyFluid(item, entry.fluid)
    if not fluidApplied then return false, fluidReason end
    local radioApplied, radioReason = applyRadioState(item, entry.radio)
    if not radioApplied then return false, radioReason end
    local visualApplied, visualReason = applyItemVisual(item, entry.visual)
    if not visualApplied then return false, visualReason end
    local personal = type(entry.personal) == "table" and entry.personal or nil
    local key = personal and text(personal.key, "", 128) or ""
    if personal and SC.PersonalItems and type(SC.PersonalItems.restoreMarker) == "function" then
        local marked, reason = SC.PersonalItems.restoreMarker(item, personal, entry.favorite)
        if not marked then return false, "personal inventory marker could not be restored: " .. tostring(reason) end
        restoredKeys[key] = item
    end
    if restoredName ~= nil then
        local named, actual = itemTitles.read(item)
        if not named or actual ~= restoredName then return false, "custom item title restoration was not retained" end
    end
    return true
end

local function clearActorInventory(actor, inventory)
    invoke(actor, "setPrimaryHandItem", nil)
    invoke(actor, "setSecondaryHandItem", nil)
    local wornOk, worn = invoke(actor, "getWornItems")
    if wornOk and worn ~= nil then
        local wornItems = {}
        for index = 0, math.min(listSize(worn), 128) - 1 do
            local entry = listGet(worn, index)
            local itemOk, item = invoke(entry, "getItem")
            if itemOk and item ~= nil then wornItems[#wornItems + 1] = item end
        end
        for index = #wornItems, 1, -1 do invoke(actor, "removeWornItem", wornItems[index], false) end
    end
    local attachedOk, attached = invoke(actor, "getAttachedItems")
    if attachedOk and attached ~= nil then
        local attachedItems = {}
        for index = 0, math.min(listSize(attached), 64) - 1 do
            local entry = listGet(attached, index)
            local itemOk, item = invoke(entry, "getItem")
            if itemOk and item ~= nil then attachedItems[#attachedItems + 1] = item end
        end
        for index = #attachedItems, 1, -1 do invoke(actor, "removeAttachedItem", attachedItems[index]) end
    end
    local itemsOk, items = invoke(inventory, "getItems")
    if not itemsOk or items == nil then return false, "native inventory item list is unavailable" end
    local roots = {}
    for index = 0, listSize(items) - 1 do roots[#roots + 1] = listGet(items, index) end
    for index = #roots, 1, -1 do
        if not invoke(inventory, "Remove", roots[index]) then
            return false, "generated inventory item could not be removed"
        end
    end
    local verifyOk, verifyItems = invoke(inventory, "getItems")
    if not verifyOk or listSize(verifyItems) ~= 0 then
        return false, "generated inventory did not clear completely"
    end
    return true
end

local function inventoryContainsIdentity(inventory, item)
    if inventory == nil or item == nil then return nil end
    local itemsOk, items = invoke(inventory, "getItems")
    if not itemsOk or items == nil then return nil end
    local count = listSize(items)
    if count > 8192 then return nil end
    for index = 0, count - 1 do
        if listGet(items, index) == item then return true end
    end
    return false
end

local function journalCreatedItem(item, context, inventory, root)
    local created = { item = item, inventory = inventory, nativeId = nil }
    if type(context.created) == "table" then
        context.created[#context.created + 1] = created
    end
    context.currentInventory = inventory
    if root == true then context.rootItem = item end
    return created
end

local function markCreatedItem(item, context, root, created)
    if context.recoveryId == nil then return true end
    -- Attach the durable build identity before asking for an optional native
    -- ID. A failed ID read must not turn an already inserted object into an
    -- unmarked partial that cannot be found after reload.
    local dataOk, data = invoke(item, "getModData")
    local markers = context.markerKeys
    if dataOk and type(data) == "table" then
        data[markers.build] = context.recoveryId
        if root == true then
            data[markers.id] = context.recoveryId
            data[markers.state] = "building"
        end
    end
    local nativeIdOk, nativeId = invoke(item, "getID")
    if created then created.nativeId = nativeIdOk and nativeId or nil end
    if root == true then context.rootNativeId = nativeIdOk and nativeId or nil end
    if not dataOk or type(data) ~= "table" then
        return false, "recovery reconstruction identity could not be attached"
    end
    if not nativeIdOk or nativeId == nil then
        return false, "recovery reconstruction native identity is unavailable"
    end
    return true
end

local function clearCreatedBuildMarkers(context)
    local markers = context.markerKeys
    for _, created in ipairs(context.created) do
        local dataOk, data = invoke(created.item, "getModData")
        if not dataOk or type(data) ~= "table" then
            return false, "recovery reconstruction marker could not be finalized"
        end
        if data[markers.build] == context.recoveryId then
            data[markers.build] = nil
        end
    end
    local dataOk, data = invoke(context.rootItem, "getModData")
    if not dataOk or type(data) ~= "table"
        or data[markers.id] ~= context.recoveryId then
        return false, "recovery reconstruction root identity changed"
    end
    data[markers.state] = "verified"
    return true
end

local function cleanupCreatedItems(context)
    local markers = context.markerKeys
    local complete = true
    for index = #context.created, 1, -1 do
        local created = context.created[index]
        local item, candidates, seen = created.item, {}, {}
        local itemComplete = true
        local function addCandidate(inventory)
            if inventory ~= nil and not seen[inventory] then
                seen[inventory] = true
                candidates[#candidates + 1] = inventory
            end
        end
        addCandidate(created.inventory)
        local ownerOk, owner = invoke(item, "getContainer")
        if ownerOk then addCandidate(owner) else itemComplete = false end
        for _, inventory in ipairs(candidates) do
            local present = inventoryContainsIdentity(inventory, item)
            if present == true then invoke(inventory, "Remove", item) end
            if inventoryContainsIdentity(inventory, item) ~= false then itemComplete = false end
        end
        local afterOk, afterOwner = invoke(item, "getContainer")
        if not afterOk or afterOwner ~= nil then itemComplete = false end
        local worldOk, worldItem = invoke(item, "getWorldItem")
        if not worldOk or worldItem ~= nil then itemComplete = false end
        if not itemComplete then
            complete = false
            -- Children and weapon parts are journaled after their root. Keep
            -- that root as a durable anchor when a later artifact cannot be
            -- removed, instead of cleaning the only object recovery can find.
            break
        end
    end
    if complete then
        for _, created in ipairs(context.created) do
            local dataOk, data = invoke(created.item, "getModData")
            if dataOk and type(data) == "table" then
                if data[markers.build] == context.recoveryId then
                    data[markers.build] = nil
                end
                if data[markers.id] == context.recoveryId then
                    data[markers.id] = nil
                    data[markers.state] = nil
                end
            end
        end
    end
    return complete
end

local function createRecoveryItem(itemType)
    -- Build 42's public Lua factory returns an unattached native object.
    -- InventoryItemFactory is not exposed in the live Lua environment.
    if type(instanceItem) == "function" then
        local created,item = pcall(instanceItem,itemType)
        if not created or item == nil then
            return false,"inventory item could not be instantiated: "..tostring(itemType)..": "..tostring(item)
        end
        return true,item
    end
    -- Keep compatibility with older adapters and isolated fixture providers.
    local factory = type(_G) == "table" and rawget(_G, "InventoryItemFactory") or nil
    if factory == nil then
        return false, "recovery reconstruction item factory is unavailable"
    end
    local createdOk, item = staticInvoke(factory, "CreateItem", itemType)
    if not createdOk or item == nil then
        return false, "inventory item could not be created: " .. tostring(itemType)
    end
    return true, item
end

local function addCreatedItem(parentInventory, entry, context, root)
    -- A type-only animal shell has no permissible native tooltip, save or
    -- equip operation. Only ordinary companion snapshots may archive it.
    if nativeAnimals.isLegacyShell(entry) then return false, "legacy animal has no native payload" end
    local itemType, nativeId = entry.type, entry.nativeId
    -- Detached restores always journal insertions for rollback. A recovery
    -- ID adds durable markers, but callers can omit it and still fail verification.
    if not entry.nativeAnimal and context.preserveNativeIds and context.created == nil then
        local created,item = createRecoveryItem(itemType)
        if not created then return false,item end
        local assigned = invoke(item,"setID",nativeId)
        local readOkay,actual = invoke(item,"getID")
        if not assigned or not readOkay or actual ~= nativeId then return false,"native item identity assignment failed" end
        local addedOkay,added = invoke(parentInventory,"AddItem",item)
        local afterOkay,after = invoke(item,"getID")
        if not addedOkay or added ~= item or not afterOkay or after ~= nativeId then
            return false,"native item identity insertion was not verified"
        end
        context.currentInventory = parentInventory
        return true,item
    end
    if not entry.nativeAnimal and context.recoveryId == nil and not context.preserveNativeIds then
        -- Older inventory adapters can construct by type without exposing a factory.
        local addedOk, item = invoke(parentInventory, "AddItem", itemType)
        if not addedOk or item == nil then
            return false, "inventory item could not be restored: " .. tostring(itemType)
        end
        if context.created then
            journalCreatedItem(item, context, parentInventory, root)
        else
            context.currentInventory = parentInventory
        end
        return true, item
    end

    -- Create first so the exact native object can enter the attempt ledger
    -- before AddItem executes any re-entrant or throwing mutation.
    local item, reason
    if entry.nativeAnimal then
        item, reason = nativeAnimals.create(entry)
    else
        local createdOk, result = createRecoveryItem(itemType)
        if createdOk then item = result else reason = result end
    end
    if item == nil then return false, reason end
    if not entry.nativeAnimal and context.preserveNativeIds then
        local assigned = invoke(item, "setID", nativeId)
        local readOkay, actual = invoke(item, "getID")
        if not assigned or not readOkay or actual ~= nativeId then
            return false, "native item identity assignment failed"
        end
    end
    local created = journalCreatedItem(item, context, parentInventory, root)
    local addedOk, added = invoke(parentInventory, "AddItem", item)
    -- Even when AddItem threw after mutation, attach all identity evidence to
    -- the retained pointer before returning control to cleanup.
    local marked, markReason = markCreatedItem(item, context, root, created)
    if not marked then return false, markReason end
    if not addedOk or added ~= item then
        return false, "inventory item insertion was not acknowledged: " .. tostring(itemType)
    end
    if context.preserveNativeIds then
        local idOkay, restoredId = invoke(item, "getID")
        if not idOkay or restoredId ~= nativeId then
            return false, "native item identity insertion was not verified"
        end
    end
    local member = inventoryContainsIdentity(parentInventory, item)
    local ownerOk, owner = invoke(item, "getContainer")
    if member ~= true or not ownerOk or owner ~= parentInventory then
        return false, "inventory item insertion ownership is unverified: " .. tostring(itemType)
    end
    if entry.nativeAnimal then
        local verified, reason = nativeAnimals.verifyObject(item, entry, parentInventory)
        if not verified then return false, reason end
    end
    return true, item
end

local function addInventoryNode(parentInventory, entry, context, depth)
    local personal = type(entry.personal) == "table" and entry.personal or nil
    local personalKey = personal and text(personal.key, "", 128) or ""
    if personalKey ~= "" and context.restoredKeys[personalKey] then
        if context.preserveNativeIds then return false,"duplicate personal identity in exact inventory" end
        context.byId[entry.id] = context.restoredKeys[personalKey]
        SC.Diagnostics.report("personal-item", personal.ownerId,
            "duplicate personal key ignored during restore", personalKey)
        return true, context.restoredKeys[personalKey]
    end
    local addedOk, item = addCreatedItem(parentInventory, entry, context, depth == 1)
    if not addedOk then return false, item end
    context.byId[entry.id] = item
    local stateOk, stateReason = applyItemState(item, entry, context.restoredKeys,
        context.recoveryId and context.ignoredKeys or nil)
    if not stateOk then return false, stateReason end
    if #entry.children > 0 then
        local nestedOk, nested = invoke(item, "getInventory")
        if not nestedOk or nested == nil then return false, "nested inventory could not be restored: " .. entry.type end
        for _, child in ipairs(entry.children) do
            local childOk, childReason = addInventoryNode(nested, child, context, depth + 1)
            if not childOk then return false, childReason end
        end
    end
    for _, partEntry in ipairs(entry.weaponParts) do
        local partOk, part = addCreatedItem(
            context.rootInventory, partEntry, context, false)
        if not partOk then return false, part end
        context.byId[partEntry.id] = part
        local partStateOk, partStateReason = applyItemState(part, partEntry,
            context.restoredKeys, context.recoveryId and context.ignoredKeys or nil)
        if not partStateOk then return false, partStateReason end
        if not invoke(context.rootInventory, "Remove", part) then
            return false, "weapon part could not leave the root inventory"
        end
        if not invoke(item, "attachWeaponPart", part, false) then
            return false, "weapon part could not be attached: " .. partEntry.type
        end
    end
    return true, item
end

function persistence.restoreDetachedItemIn(inventory, source, recoveryId, markerContract)
    if inventory == nil then return nil, "detached item owner inventory is unavailable" end
    local snapshot, reason = persistence.validateDetachedItem(source)
    if snapshot == nil then return nil, reason end
    local beforeOk, beforeItems = invoke(inventory, "getItems")
    if not beforeOk or beforeItems == nil then
        return nil, "detached item owner inventory list is unavailable"
    end
    if recoveryId ~= nil and (type(recoveryId) ~= "string"
        or recoveryId == "" or #recoveryId > 128) then
        return nil, "detached recovery identity is invalid"
    end
    local markers = detachedMarkerKeys(markerContract)
    local ignored = detachedIgnoredKeys(markerContract)
    if not markers or not ignored then return nil, "detached recovery marker contract is invalid" end
    local context = {
        rootInventory = inventory, byId = {}, restoredKeys = {}, created = {},
        recoveryId = recoveryId, markerKeys = markers, ignoredKeys = ignored,
        preserveNativeIds = snapshot.preserveNativeIds == true,
    }
    local applied, item = addInventoryNode(inventory, snapshot.roots[1], context, 1)
    if applied then
        local verified, verifyReason = verifyDetachedItem(item, snapshot, markerContract, item == context.rootItem)
        if verified and recoveryId ~= nil then
            verified, verifyReason = clearCreatedBuildMarkers(context)
        end
        if verified then return item end
        applied, item = false, verifyReason
    end

    -- addInventoryNode can fail after AddItem mutates the root. Roll back only
    -- identities introduced by this attempt and preserve every pre-existing item.
    local cleaned = cleanupCreatedItems(context)
    if not cleaned then
        return nil, item, context.rootItem, context.rootNativeId, false
    end
    return nil, item, nil, nil, true
end

function persistence.restoreDetachedItem(actor, source, recoveryId, markerContract)
    if actor == nil then return nil, "detached item owner is unavailable" end
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then
        return nil, "detached item owner inventory is unavailable"
    end
    return persistence.restoreDetachedItemIn(inventory, source, recoveryId, markerContract)
end

local function reportEquipmentFallback(companionId, kind, location, reason)
    if SC.Diagnostics == nil or type(SC.Diagnostics.report) ~= "function" then return end
    pcall(SC.Diagnostics.report, "persistence", companionId,
        "saved " .. tostring(kind) .. " item left in inventory",
        "location=" .. tostring(location) .. "; reason=" .. tostring(reason))
end

local function applyEquipment(actor, equipment, byId, companionId)
    equipment = type(equipment) == "table" and equipment or {}
    if equipment.primary ~= nil then
        local item = byId[equipment.primary]
        local set = item ~= nil and invoke(actor, "setPrimaryHandItem", item)
        local readOk, readItem = invoke(actor, "getPrimaryHandItem")
        if not set or not readOk or readItem ~= item then
            return false, "primary hand item could not be equipped"
        end
    end
    if equipment.secondary ~= nil then
        local item = byId[equipment.secondary]
        local set = item ~= nil and invoke(actor, "setSecondaryHandItem", item)
        local readOk, readItem = invoke(actor, "getSecondaryHandItem")
        if not set or not readOk or readItem ~= item then
            return false, "secondary hand item could not be equipped"
        end
    end
    for _, worn in ipairs(type(equipment.worn) == "table" and equipment.worn or {}) do
        local item = byId[worn.id]
        if item == nil then
            return false, "worn item reference is missing at " .. tostring(worn.location)
        end
        -- Build 42's setWornItem takes an ItemBodyLocation object, not the
        -- location string we persist (that string is the location's toString,
        -- e.g. "base:pants"). The item carries its own canonical body location, so
        -- resolve it from the item; without this the call finds no matching
        -- overload and every companion (and faction member) reloads naked.
        local locOk, bodyLocation = invoke(item, "getBodyLocation")
        local location = (locOk and bodyLocation ~= nil) and bodyLocation or nil
        if location == nil then
            -- Bags and other equippable containers have no getBodyLocation() (that
            -- is for worn clothing); their worn slot comes from canBeEquipped().
            -- Without this a companion reloaded with its backpack (e.g. base:back)
            -- left in inventory instead of on its back, and setWornItem was handed
            -- the persisted location string, which finds no matching overload.
            local equipOk, equipLocation = invoke(item, "canBeEquipped")
            if equipOk and equipLocation ~= nil then location = equipLocation end
        end
        location = location or worn.location
        local equipped, equipResult = invoke(actor, "setWornItem", location, item)
        local atOk, atItem = invoke(actor, "getWornItem", location)
        local readOk, readItem = invoke(actor, "isEquippedClothing", item)
        local retained = (atOk and atItem == item)
            or (readOk and readItem == true)
        if not equipped or equipResult == false or not retained then
            -- Body-location names can disappear when Build 42 or a clothing mod
            -- changes. The item tree is already restored exactly; retaining the
            -- item in inventory is safer than rolling back the entire actor.
            reportEquipmentFallback(companionId, "worn", worn.location,
                not equipped and equipResult or "equip_not_retained")
        end
    end
    local radios = {}
    for _, attached in ipairs(type(equipment.attached) == "table" and equipment.attached or {}) do
        local item = byId[attached.id]
        if item == nil then
            return false, "attached item reference is missing at " .. tostring(attached.location)
        end
        if attached.radioHotbar then
            radios[#radios+1] = {item=item,attachment=attached}
        else
            local equipped, equipReason = invoke(actor, "setAttachedItem", attached.location, item)
            if not equipped then
                reportEquipmentFallback(companionId, "attached", attached.location, equipReason)
            end
        end
    end
    -- Clothing and existing tools must already occupy their real slots
    -- before any saved radio can claim a pocket.
    for _, row in ipairs(radios) do
        local radio, attached = SC.RadioEndpoints, row.attachment
        local restored, reason
        if radio and radio.restoreAttachment then
            restored, reason = radio.restoreAttachment(actor,row.item,attached.radioHotbar)
        end
        if restored ~= true then
            reportEquipmentFallback(companionId,"radio_hotbar",attached.location,reason or "radio_attachment_unavailable")
        end
    end
    return true
end

local function applyInventory(actor, entries, companionId)
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then
        return false, "native inventory is unavailable"
    end
    local snapshot, snapshotReason = normalizeInventorySnapshot(entries)
    if not snapshot then return false, snapshotReason end
    local cleared, clearReason = clearActorInventory(actor, inventory)
    if not cleared then return false, clearReason end
    local context = { rootInventory = inventory, byId = {}, restoredKeys = {},
        preserveNativeIds = snapshot.preserveNativeIds == true }
    for _, entry in ipairs(snapshot.roots) do
        local applied, reason = addInventoryNode(inventory, entry, context, 1)
        if not applied then return false, reason end
    end
    local equipped, equipReason = applyEquipment(
        actor, snapshot.equipment, context.byId, companionId)
    if not equipped then return false, equipReason end
    context.snapshot = snapshot
    return true, context
end
persistence._applyInventoryForTests = applyInventory

local function applyNestedKeepsake(actor, possessions, context)
    if type(context) ~= "table" or type(context.snapshot) ~= "table"
        or context.snapshot.legacy ~= true then return true end
    local keepsake = type(possessions) == "table" and possessions.keepsake or nil
    if type(keepsake) ~= "table" or keepsake.status ~= "carried"
        or type(keepsake.nestedCarried) ~= "table" then return true end
    local key = text(keepsake.key, "", 128)
    if key == "" or context.restoredKeys[key] then return true end
    local entry, copyReason = stableCopy(keepsake.nestedCarried, 5, 128,
        "$.possessions.keepsake.nestedCarried")
    if type(entry) ~= "table" then
        return false, "nested personal snapshot is invalid: " .. tostring(copyReason)
    end
    entry.personal = {
        version = 1,
        ownerId = text(keepsake.ownerId, "", 80),
        key = key,
        kind = text(keepsake.kind, "memento", 48),
    }
    entry.id = "legacy-keepsake"
    entry.children = type(entry.children) == "table" and entry.children or {}
    entry.weaponParts = type(entry.weaponParts) == "table" and entry.weaponParts or {}
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then return false, "native inventory is unavailable" end
    return addInventoryNode(inventory, entry, context, 1)
end

-- Perks Build 42 grants at character creation rather than earning from zero.
-- Mirrors SCBackground's passive baseline.
local passivePerkFloor = { Strength = true, Fitness = true }

-- Build every native step before the first live setter. The same restore path
-- below applies exact perk levels, XP and any book multiplier on both sides.
function persistence.prepareSkillAdjustment(actor, changes)
    local perks = type(_G) == "table" and rawget(_G, "Perks") or nil
    local xpOk, xp = invoke(actor, "getXp")
    if not perks or not xpOk or not xp then return nil end
    local _, maximum = fieldValue(perks, "MAX")
    local _, none = fieldValue(perks, "None")
    local plan, originals, measured = {}, {}, {}
    local keys = sortedKeys(changes)
    for _, id in ipairs(keys) do
        local perkOk, perk = staticInvoke(perks, "FromString", id)
        local idOk, actualId = invoke(perk, "getId")
        if not perkOk or not perk or perk == maximum or perk == none or not idOk or actualId ~= id then
            return nil, nil, id
        end
        local levelOk, before = invoke(actor, "getPerkLevel", perk)
        before = levelOk and finite(before, nil) or nil
        if before == nil or before < 0 or before > 10 or before ~= math.floor(before) then return nil end
        local after = math.max(0, math.min(10, before + changes[id]))
        measured[id] = 0
        if after ~= before then
            local xpKnown, progress = invoke(xp, "getXP", perk)
            local atFloor, lower = invoke(perk, "getTotalXpForLevel", before)
            local atTarget, target = invoke(perk, "getTotalXpForLevel", after)
            progress = xpKnown and finite(progress, nil) or nil
            lower = atFloor and finite(lower, nil) or nil
            target = atTarget and finite(target, nil) or nil
            if progress == nil or lower == nil or target == nil or progress < lower
                or before == 10 and progress ~= lower then return nil end
            if before < 10 and after < 10 then
                local nextKnown, ceiling = invoke(perk, "getTotalXpForLevel", before + 1)
                local goalKnown, goal = invoke(perk, "getTotalXpForLevel", after + 1)
                ceiling = nextKnown and finite(ceiling, nil) or nil
                goal = goalKnown and finite(goal, nil) or nil
                if not ceiling or not goal or ceiling <= lower or goal <= target or progress >= ceiling then
                    return nil
                end
                local fraction = (progress - lower) / (ceiling - lower)
                target = math.min(goal - 0.01, target + fraction * (goal - target))
            end
            local bookKnown, multiplier = invoke(xp, "getMultiplier", perk)
            multiplier = bookKnown and finite(multiplier, nil) or nil
            if multiplier == nil or multiplier < 0 then return nil end
            local original = { id = id, level = before, xp = progress }
            originals[#originals + 1] = original
            plan[#plan + 1] = { before = original, after = { id = id, level = after, xp = target },
                multiplier = multiplier }
        end
    end
    if #originals > 0 then captureSkillMultipliers(actor, originals) end
    for _, change in ipairs(plan) do
        local book = change.before.multiplier
        if change.multiplier > 0 and (book == nil or math.abs(book.value - change.multiplier) > 0.001) then
            return nil
        end
        change.after.multiplier = book
        if change.before.id == "Fitness" then
            change.fitness = SC.Vitals.characterStat(actor, "FITNESS")
            if change.fitness == nil then return nil end
        end
    end
    return plan, measured
end

local function applySkills(actor, skills, options)
    skills = type(skills) == "table" and skills or {}
    local perks = type(_G) == "table" and rawget(_G, "Perks") or nil
    local xpOk, xp = invoke(actor, "getXp")
    if perks == nil or not xpOk or xp == nil then
        return #skills == 0,
            #skills > 0 and "native skill API is unavailable" or nil
    end
    for _, entry in ipairs(skills) do
        if type(entry) == "table" and type(entry.id) == "string" then
            -- Saved keys are canonical IDs (Doctor), not translated display
            -- names (First Aid). Unknown IDs resolve to the native MAX sentinel.
            local perkOk, perk = staticInvoke(perks, "FromString", entry.id)
            local idOk, resolvedId = invoke(perk, "getId")
            local _, maximum = fieldValue(perks, "MAX")
            local _, none = fieldValue(perks, "None")
            if not perkOk or perk == nil or perk == maximum or perk == none
                or not idOk or resolvedId ~= entry.id then
                return false, "unknown perk in save record: " .. entry.id
            end
            local level = math.max(0, math.min(10, math.floor(finite(entry.level, 0))))
            local currentOk, current = invoke(actor, "getPerkLevel", perk)
            current = currentOk and finite(current, nil) or nil
            if current == nil or current < 0 or current > 10 or current ~= math.floor(current) then
                return false, "native perk level is unavailable: " .. entry.id
            end
            local exactPassive = options and options.exactPassive
            if passivePerkFloor[entry.id] and exactPassive ~= true
                and not (type(exactPassive) == "table" and exactPassive[entry.id] == true) then
                -- The background already seeded the vanilla passive baseline on
                -- this freshly created actor. A save written before that seeding
                -- carries Strength/Fitness 0, and restoring it verbatim would put
                -- the companion back below character creation. Restore earned
                -- progress, never a regression past what spawn established.
                level = math.max(level, current)
            end
            if current ~= level then
                -- Native setXPToLevel changes only the XP map. Restore the
                -- separate PerkInfo level before adding its earned remainder.
                local changed = invoke(actor, "setPerkLevelDebug", perk, level)
                local verified, actual = invoke(actor, "getPerkLevel", perk)
                if not changed or not verified or actual ~= level then
                    return false, "native perk level could not be restored: " .. entry.id
                end
            end
            local setOk = invoke(xp, "setXPToLevel", perk, level)
            if not setOk then
                return false, "perk level could not be restored: " .. entry.id
            end
            if entry.xp ~= nil then
                local currentOk, current = invoke(xp, "getXP", perk)
                current = currentOk and finite(current, nil) or nil
                if current == nil then return false, "native skill XP is unavailable: " .. entry.id end
                local delta = finite(entry.xp, 0) - current
                if delta > 0 then
                    -- The full overload with every boost and multiplier off
                    -- restores the saved remainder exactly, so ordinary levels
                    -- come back as saved.
                    local added = invoke(xp, "AddXP", perk, delta, true, false, false, false)
                    local verified, actual = invoke(xp, "getXP", perk)
                    actual = verified and finite(actual, nil) or nil
                    if not added or actual == nil or math.abs(actual - finite(entry.xp, 0)) > 0.001 then
                        return false, "native skill XP could not be restored: " .. entry.id
                    end
                end
            end
            -- After the XP, so restoring it cannot cross the book's range and
            -- end it. A lost book bonus is not worth failing the restore.
            if options and options.strict then
                local levelOk, actualLevel = invoke(actor, "getPerkLevel", perk)
                local xpOk, actualXp = invoke(xp, "getXP", perk)
                actualXp = xpOk and finite(actualXp, nil) or nil
                if not levelOk or actualLevel ~= level or actualXp == nil
                    or math.abs(actualXp - entry.xp) > 0.001 then
                    return false, "native skill adjustment did not match: " .. entry.id
                end
            end
            if entry.multiplier ~= nil then
                local multiplier = normalizeSkillMultiplier(entry.multiplier)
                local restored = false
                if multiplier ~= nil then
                    restored = invoke(xp, "addXpMultiplier", perk, multiplier.value,
                        multiplier.minLevel, multiplier.maxLevel)
                    local readOk, actual = invoke(xp, "getMultiplier", perk)
                    actual = readOk and finite(actual, nil) or nil
                    restored = restored and actual ~= nil and math.abs(actual - multiplier.value) < 0.001
                end
                if not restored and options and options.strict then
                    return false, "native skill multiplier adjustment did not match: " .. entry.id
                end
                if not restored and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                    SC.Diagnostics.report("persistence", "skill-book",
                        "saved skill-book progress was not restored", entry.id)
                end
            end
        end
    end
    return true
end

persistence.applySkills = applySkills
persistence._applySkillsForTests = applySkills

local function appearanceColor(saved)
    return immutableColor(saved)
end

local function sameAppearanceColor(expected, actual)
    if type(expected) ~= "table" then return true end
    if type(actual) ~= "table" then return false end
    for _, key in ipairs({ "r", "g", "b", "a" }) do
        if math.abs(finite(expected[key], key == "a" and 1 or 0)
            - finite(actual[key], -10)) > 0.001 then return false end
    end
    return true
end

local function appearanceMatches(expected, actual)
    if type(expected) ~= "table" or type(actual) ~= "table" then return false end
    for _, key in ipairs({ "hairModel", "beardModel", "nonAttachedHair",
        "skinTexture", "skinTextureIndex", "bodyHairIndex" }) do
        if expected[key] ~= nil and tostring(actual[key]) ~= tostring(expected[key]) then
            return false
        end
    end
    for _, key in ipairs({ "hairColor", "naturalHairColor", "beardColor",
        "naturalBeardColor", "skinColor" }) do
        if not sameAppearanceColor(expected[key], actual[key]) then return false end
    end
    return true
end

local function applyAppearance(actor, saved)
    if type(saved) ~= "table" then return true end -- legacy records
    local visual = humanVisual(actor)
    if visual == nil then return false, "native human visual is unavailable" end
    local function applyScalar(field, setter)
        if saved[field] == nil then return true end
        local value = saved[field]
        if field == "skinTextureIndex" or field == "bodyHairIndex" then
            value = math.floor(finite(value, 0))
        else
            value = tostring(value)
        end
        local applied, reason = invoke(visual, setter, value)
        return applied, reason
    end
    for _, entry in ipairs({
        { "skinTextureIndex", "setSkinTextureIndex" },
        { "skinTexture", "setSkinTextureName" },
        { "hairModel", "setHairModel" },
        { "beardModel", "setBeardModel" },
        { "nonAttachedHair", "setNonAttachedHair" },
        { "bodyHairIndex", "setBodyHairIndex" },
    }) do
        local applied, reason = applyScalar(entry[1], entry[2])
        if not applied then
            return false, "saved appearance could not restore " .. entry[1]
                .. ": " .. tostring(reason)
        end
    end
    for _, entry in ipairs({
        { "hairColor", "setHairColor" },
        { "naturalHairColor", "setNaturalHairColor" },
        { "beardColor", "setBeardColor" },
        { "naturalBeardColor", "setNaturalBeardColor" },
        { "skinColor", "setSkinColor" },
    }) do
        if saved[entry[1]] ~= nil then
            local color, colorReason = appearanceColor(saved[entry[1]])
            if color == nil then return false, colorReason end
            local applied, reason = invoke(visual, entry[2], color)
            if not applied then
                return false, "saved appearance could not restore " .. entry[1]
                    .. ": " .. tostring(reason)
            end
        end
    end
    local reset = invoke(actor, "resetModelNextFrame")
    if not reset then reset = invoke(actor, "resetModel") end
    if not reset then return false, "restored appearance could not refresh its model" end
    local verified = captureAppearance(actor)
    if not appearanceMatches(saved, verified) then
        return false, "native appearance did not retain its restored state"
    end
    return true
end
persistence.applyAppearance = applyAppearance
persistence._applyAppearanceForTests = applyAppearance

local function initializeRestoredActor(actor, input, saved, waking)
    if saved.rescueLeg ~= nil then
        if not rescueData.valid(saved) then return false, "invalid rescue injury record" end
        if not saved.recruited and (input.id ~= saved.id or input.recruited ~= false
            or input.factionId ~= saved.factionId or input.factionRole ~= saved.factionRole
            or input.factionLeader ~= true or not rescueData.owned(saved, waking)) then
            return false, "invalid resident rescue owner"
        end
        if not SC.Rescue or type(SC.Rescue.mobility) ~= "function" then
            return false, "rescue provider is unavailable"
        end
    end
    local serial = type(saved.order) == "table" and saved.order.commandSerial or nil
    if serial ~= nil then
        if SC.Commands and SC.Commands.restoreCommandSerial then
            local restored,reason = SC.Commands.restoreCommandSerial(actor,serial)
            if restored ~= true then return false,reason end
        else
            local okay,data = invoke(actor,"getModData")
            if not okay or type(data) ~= "table" then return false,"saved command serial could not be restored" end
            data.SC_CommandSerial = serial
        end
    end
    local inventoryOk, contextOrReason = applyInventory(actor, saved.inventory, saved.id)
    local context = inventoryOk and contextOrReason or nil
    local inventoryReason = (not inventoryOk) and contextOrReason or nil
    if not inventoryOk then return false, inventoryReason end
    local nestedOk, nestedReason = applyNestedKeepsake(actor, saved.possessions, context)
    if not nestedOk then return false, nestedReason end
    local exactPassive = type(saved.addonAdjustments) == "table" and saved.addonAdjustments.exactPassive
    local skillsOk, skillsReason = applySkills(actor, saved.skills or {},
        exactPassive and { exactPassive = exactPassive } or nil)
    if not skillsOk then return false, skillsReason end
    local recipesOk, recipesReason = persistence.applyKnownRecipes(actor, saved.knownRecipes)
    if not recipesOk then return false, recipesReason end
    local readingOk, readingReason = persistence.applyReadingPages(actor, saved.readingPages)
    if not readingOk then return false, readingReason end
    local vitalsOk, vitalsReason = SC.Vitals.apply(actor, saved.vitals)
    if not vitalsOk then return false, vitalsReason end
    if saved.rescueLeg ~= nil then
        local point = saved.position
        local read, placed = invoke(actor, "restoreInjuryPosition", point.x, point.y, point.z)
        if not read or placed ~= true then return false, rescueData.blocked end
    end
    restoreFitness(actor, saved.fitnessSnapshot)
    local appearanceOk, appearanceReason = applyAppearance(actor,
        type(saved.identity) == "table" and saved.identity.appearance or nil)
    if not appearanceOk then return false, appearanceReason end
    if saved.addonBody ~= nil and SC.AddonBody and not SC.AddonBody.restore(actor, input, saved.addonBody) then
        return false, "add-on body could not be restored"
    end
    if saved.bodyVisuals ~= nil then
        local restored, field = SC.PeopleSetup.restoreBodyVisuals(actor, saved.bodyVisuals, true)
        if not restored then return false, field end
    end
    local manualWeaponSerial = math.max(0, math.floor(finite(type(saved.order) == "table"
        and saved.order.manualWeaponSerial, 0)))
    if manualWeaponSerial > 0 then
        local dataOk, data = invoke(actor, "getModData")
        if not dataOk or type(data) ~= "table" then
            return false, "manual weapon choice could not be restored"
        end
        data.SC_ManualWeaponSerial = manualWeaponSerial
    end
    do
        local dataOk, data = invoke(actor, "getModData")
        if dataOk and type(data) == "table" then
            data.LF_LootReturnPending = saved.lootReturnPending == true or nil
            data.LF_LootReturnRetryAt = saved.lootReturnPending == true and saved.lootReturnRetryAt or nil
        elseif saved.lootReturnPending == true then return false, "loot delivery obligation could not be restored" end
    end
    if type(saved.productionAction) == "table" and saved.productionAction.kind == "saw_logs" then
        local dataOk, data = invoke(actor, "getModData")
        if not dataOk or type(data) ~= "table" then
            return false, "production action receipt could not be restored"
        end
        data.LF_ProductionSawReceipt = {
            orderId = saved.productionAction.orderId,
            logKey = saved.productionAction.logKey,
            beforeCount = saved.productionAction.beforeCount,
            beforeIds = saved.productionAction.beforeIds,
            startedAt = saved.productionAction.startedAt,
        }
    end
    nativeAnimals.quarantineByActor[actor] = context.snapshot.quarantinedAnimals
    return true
end

local function noteRestoredOrder(record, saved)
    if type(saved.order) ~= "table" or not SC.StableValue.isAddonKind(saved.order.current) then return end
    local _, missing = SC.Registry.savedOrder(saved.order.current, saved.recruited, saved.order.addonIntent,
        saved.order.commandSerial or 0)
    if not missing or record.order == missing then return end

    local notices = missingOrderNotices[record.id]
    if not notices then
        notices = {}
        missingOrderNotices[record.id] = notices
    end
    if notices[missing] then return end
    notices[missing] = true
    print("[LivingFellows][order-orphan:" .. record.id .. "] missing order " .. missing
        .. " reverted to " .. record.order)
end

local function postCommittedRestore(actor, saved)
    if actor and SC.BaseFuel and type(SC.BaseFuel.rebindRestoredItems) == "function" then
        local called, rebound = pcall(SC.BaseFuel.rebindRestoredItems, actor)
        if not called or rebound ~= true then
            SC.Diagnostics.report("base-fuel", saved.id,
                "restored chore item identity recovery deferred", tostring(rebound))
        end
    end
    if actor and SC.Vehicle and type(SC.Vehicle.recoverRestoredDriverKey) == "function" then
        local called, recovered, reason = pcall(SC.Vehicle.recoverRestoredDriverKey, actor, saved)
        if not called or recovered ~= true then
            SC.Diagnostics.report("vehicle-key", saved.id, "restored driver key recovery deferred",
                tostring(called and reason or recovered))
        end
    end
    local record = actor and SC.Registry.byId(saved.id)
    if record and record.actor == actor and SC.Registry.isActive(actor, saved.id) then
        record.patientCare = SC.PatientCare and SC.PatientCare.copy(saved) or nil
        if saved.rescueLeg ~= nil then
            -- Vitals have been applied and this exact actor now owns the registry entry.
            -- A healed leg clears the marker. Splint support comes from the live part.
            record.rescueLeg = saved.rescueLeg
            SC.Rescue.mobility(actor)
            if saved.patientBed then SC.Rescue.tryBed(record, saved.patientBed) end
        end
        record.addonAdjustments = persistence.copyAdjustmentLedger(saved.addonAdjustments)
        noteRestoredOrder(record, saved)
        if SC.CompanionLife and (saved.sendAway or saved.turning) then
            SC.CompanionLife.bindRestored(record, saved.sendAway, saved.turning)
        end
        if SC.PeopleEscort and saved.escort then SC.PeopleEscort.bindRestored(record, saved.escort) end
        if SC.AddonStandoff and saved.standoff then SC.AddonStandoff.bindRestored(record, saved.standoff) end
        if saved.inventory and saved.inventory.preserveNativeIds and SC.NativeWorkout then
            SC.NativeWorkout.restoreLoan(actor)
        end
        record.runtime = type(record.runtime) == "table" and record.runtime or {}
        local archived = nativeAnimals.quarantineByActor[actor]
        if archived then
            record.runtime.quarantinedAnimals = archived
            nativeAnimals.quarantineByActor[actor] = nil
            SC.Diagnostics.report("persistence", saved.id, "legacy animal inventory items quarantined",
                tostring(#archived) .. " item(s) have no native animal payload")
        end
        local pickupIds = saved.pickupNativeIds == true or saved.restorePrimaryOnly == true
            and persistence.pickupDepartureAllowed(saved.id,saved.position)
        record.runtime.restorePrimaryOnly = pickupIds and saved.restorePrimaryOnly == true or nil
        record.runtime.pickupNativeIds = pickupIds or nil
        -- The restored actor can unload before Runtime's first health pulse.
        -- Record only its current native-health-verified square now that item,
        -- vitals and registry restoration have committed; never use saved XY.
        local called, position, reason = pcall(persistence.noteStablePosition, record)
        if not called or position == nil then
            SC.Diagnostics.report("persistence", saved.id,
                "restored companion recovery anchor deferred",
                tostring(called and reason or position))
        end
    end
end

-- Faction hibernation uses the same native restoration transaction as a save
-- load. A bare deferred spawn must not be published with only its order back.
function persistence.initializeRestoredActor(actor, input, saved)
    return initializeRestoredActor(actor, input, saved, true)
end
persistence.finishRestoredActor = postCommittedRestore

function persistence.restoreAt(saved, square)
    if type(saved) ~= "table" or not SC.Registry.isValidId(saved.id) or square == nil then
        return nil, "valid saved record and loaded square are required"
    end
    local profile = {
        id = saved.id,
        recruited = saved.recruited == true,
        source = saved.source,
        key = saved.key,
        personStayUntil = saved.personStayUntil,
        personPost = saved.personPost,
        personRecruitGuarded = saved.personRecruitGuarded,
        personLeaving = saved.personLeaving,
        personGreeting = saved.personGreeting,
        personRefusal = saved.personRefusal,
        factionId = saved.factionId,
        factionRole = saved.factionRole,
        factionLeader = saved.factionLeader == true,
        restored = true,
        identity = saved.identity,
        nickname = saved.nickname,
        nicknameMeta = saved.nicknameMeta,
        speechColorKey = saved.speechColorKey,
        state = {
            folk = saved.folk,
            folkFacts = saved.folkFacts,
            formerBandit = saved.formerBandit,
            householdRefugee = saved.householdRefugee,
            refugeeLeaveHour = saved.refugeeLeaveHour,
            order = saved.order,
            group = saved.group,
            personality = saved.personality,
            objectives = saved.objectives,
            possessions = saved.possessions,
            downtime = saved.downtime,
        },
        initialize = function(actorValue, input)
            input.factionId = saved.factionId
            input.factionRole = saved.factionRole
            input.factionLeader = saved.factionLeader == true
            if saved.merchantId then
                local known, data = invoke(actorValue, "getModData")
                if not known or type(data) ~= "table" then return false, "merchant identity unavailable" end
                data.LF_TraderId = saved.merchantId
            end
            return initializeRestoredActor(actorValue, input, saved)
        end,
    }
    if type(SC.Actor.beginSpawn) ~= "function" then
        local actor, result = SC.Actor.spawn(square, profile)
        postCommittedRestore(actor, saved)
        return actor, result
    end
    local ticket, reason = SC.Actor.beginSpawn(square, profile)
    if ticket == nil then return nil, reason end
    local actor, result = SC.Actor.pollSpawn(ticket)
    if actor ~= nil then postCommittedRestore(actor, saved) return actor, result end
    if result == "spawn_pending" then return nil, result, ticket end
    return nil, result
end

local function restoreSquareUsable(square)
    if square == nil then return false end
    local chunkOk, chunk = invoke(square, "getChunk")
    local solidOk, solid = invoke(square, "isSolid")
    local transOk, trans = invoke(square, "isSolidTrans")
    local floorOk, floor = invoke(square, "TreatAsSolidFloor")
    local freeOk, free = invoke(square, "isFree", true)
    local safeOk, safe = invoke(square, "isSafeToSpawn")
    if not chunkOk or not solidOk or not transOk or not floorOk
        or not freeOk or not safeOk then
        -- Test providers and compatibility shims may deliberately expose no
        -- world-geometry API. In that case retain the historical exact-square
        -- behavior and let the actor provider make the authoritative decision.
        return nil
    end
    return chunk ~= nil and solid ~= true and trans ~= true
        and floor == true and free == true and safe == true
end

-- invoke returns (called, value): outdoors pairs with outdoors, indoors with
-- the same room or building.
local function restoreSquareContext(origin, candidate)
    local originRoomOk, originRoom = invoke(origin, "getRoom")
    local candidateRoomOk, candidateRoom = invoke(candidate, "getRoom")
    if not originRoomOk or not candidateRoomOk then return nil end
    if originRoom == nil or candidateRoom == nil then
        return originRoom == nil and candidateRoom == nil
    end
    if originRoom == candidateRoom then return true end
    local originBuildingOk, originBuilding = invoke(originRoom, "getBuilding")
    local candidateBuildingOk, candidateBuilding = invoke(candidateRoom, "getBuilding")
    return originBuildingOk and candidateBuildingOk and originBuilding ~= nil
        and originBuilding == candidateBuilding
end

-- A saved tile can become occupied by the player, another restored companion,
-- a vehicle or newly placed furniture. The native bridge correctly rejects
-- construction there; restore should use the nearest valid tile on the saved
-- floor instead of retrying that one obstruction until permanent quarantine.
local function nearbyRestoreSquare(origin, accepts)
    local usable = restoreSquareUsable(origin)
    if not accepts and (usable == true or usable == nil)
        or accepts and usable == true and accepts(origin) then return origin end
    local cellOk, cell = invoke(origin, "getCell")
    local xOk, x = invoke(origin, "getX")
    local yOk, y = invoke(origin, "getY")
    local zOk, z = invoke(origin, "getZ")
    if not cellOk or cell == nil or not xOk or not yOk or not zOk then
        if accepts then return nil end
        return origin
    end
    local sameContext, fallback
    local radius = 6
    for distance = 1, radius do
        for dx = -distance, distance do
            for dy = -distance, distance do
                if math.max(math.abs(dx), math.abs(dy)) == distance then
                    local squareOk, square = invoke(cell, "getGridSquare",
                        math.floor(x) + dx, math.floor(y) + dy, math.floor(z))
                    if squareOk and restoreSquareUsable(square) == true
                        and (not accepts or accepts(square)) then
                        fallback = fallback or square
                        if restoreSquareContext(origin, square) == true then
                            sameContext = square
                            return sameContext
                        end
                    end
                end
            end
        end
    end
    if accepts then return sameContext or fallback end
    return sameContext or fallback or origin
end
persistence._nearbyRestoreSquareForTests = nearbyRestoreSquare
persistence._validateRecordForTests = validateRecord

-- A posted recruit keeps its native actor while the player is away. When the
-- old chunk returns, choose a freshly loaded square at the last position that
-- passed the native health contract; the old square reference may be stale.
function persistence.loadedRecoverySquare(record)
    local runtime = type(record) == "table" and record.runtime or nil
    local position = type(runtime) == "table" and copiedPosition(runtime.lastStablePosition)
        or nil
    if position == nil and type(runtime) == "table"
        and type(runtime.lastStableSnapshot) == "table" then
        position = copiedPosition(runtime.lastStableSnapshot.position)
    end
    if position == nil then return nil, "no_verified_position" end
    local x, y = position.x, position.y
    if record.rescueLeg ~= nil then x, y = math.floor(x), math.floor(y) end
    local origin = SC.GameplayUtil and SC.GameplayUtil.gridSquare(x, y, position.z) or nil
    if origin == nil then return nil, "saved_square_unloaded" end
    if record.rescueLeg ~= nil then
        if SC.Actor and SC.Actor.canRestorePatient and SC.Actor.canRestorePatient(origin) then
            return origin, "last_verified_position"
        end
        return nil, "no_safe_loaded_recovery_square"
    end
    local candidate = nearbyRestoreSquare(origin)
    if restoreSquareUsable(candidate) ~= true then
        return nil, "no_safe_loaded_recovery_square"
    end
    return candidate, "last_verified_position"
end

-- A companion saved in a native seat comes back on foot beside its car. The
-- car's runtime id is reassigned whenever the game loads it, so a stored
-- passenger keyed by the saved id could wait for a car that never matches.
-- Only a record without a usable position keeps the stored-passenger import.
local function restoresOnFoot(record)
    local vehicle = type(record) == "table" and record.vehicle or nil
    if type(vehicle) ~= "table" or vehicle.stored ~= false then return false end
    local position = record.position
    return type(position) == "table" and finite(position.x, nil) ~= nil
        and finite(position.y, nil) ~= nil and finite(position.z, nil) ~= nil
end

local function usesVehicleImport(record)
    return type(record) == "table" and record.vehicle ~= nil
        and not restoresOnFoot(record)
end

local function squareFor(record)
    if type(getCell) ~= "function" then return nil end
    if record.restorePrimaryOnly == true then
        local at = record.position
        if type(at) ~= "table" or SCSplitScreenProbe == nil then return nil end
        local called, contains = pcall(function()
            return SCSplitScreenProbe.primaryAreaContains(at.x, at.y, at.z)
        end)
        if (not called or contains ~= true)
            and not persistence.pickupDepartureAllowed(record.id, at) then return nil end
    end
    if restoresOnFoot(record) and SC.Vehicle ~= nil
        and type(SC.Vehicle.reloadedCarSquare) == "function" then
        local car = type(record.vehicle.vehicle) == "table" and record.vehicle.vehicle or {}
        local door = SC.Vehicle.reloadedCarSquare({
            sqlId = car.sqlId, seat = record.vehicle.seat,
        })
        if door ~= nil then return door end
    end
    local ok, cell = pcall(getCell)
    if not ok or cell == nil then return nil end
    local position = record.position
    if type(position) ~= "table" or finite(position.x, nil) == nil
        or finite(position.y, nil) == nil or finite(position.z, nil) == nil then
        return nil
    end
    local squareOk, square = invoke(cell, "getGridSquare",
        math.floor(position.x), math.floor(position.y), math.floor(position.z))
    if record.rescueLeg ~= nil then
        if squareOk and square then
            if SC.Actor and SC.Actor.canRestorePatient and SC.Actor.canRestorePatient(square) then return square end
            return nil, rescueData.blocked
        end
        return nil
    end
    if squareOk and record.restoreCamp then
        return nearbyRestoreSquare(square, function(candidate)
            local at = positionOf(candidate)
            if not atRestoreCamp(at, record.restoreCamp) then return false end
            local called, contains = pcall(function()
                return SCSplitScreenProbe.primaryAreaContains(at.x, at.y, at.z)
            end)
            return called and contains == true
        end)
    end
    local candidate = squareOk and nearbyRestoreSquare(square) or nil
    if candidate and record.restorePrimaryOnly == true then
        local at = positionOf(candidate)
        local called, contains = pcall(function()
            return at and SCSplitScreenProbe.primaryAreaContains(at.x, at.y, at.z)
        end)
        if (not called or contains ~= true)
            and not persistence.pickupDepartureAllowed(record.id, at) then return nil end
    end
    return candidate
end

local function importVehicleRecord(record)
    if type(record) ~= "table" or type(record.vehicle) ~= "table"
        or SC.Vehicle == nil then
        return false, "vehicle persistence adapter is unavailable"
    end
    if record.vehicle.stored == true and type(SC.Vehicle.importStored) == "function" then
        return SC.Vehicle.importStored(record)
    end
    if record.vehicle.stored == false and type(SC.Vehicle.importNativeSeat) == "function" then
        return SC.Vehicle.importNativeSeat(record)
    end
    return false, "vehicle save record has an unsupported seating state"
end

local permanentRestoreTokens = {
    "unknown perk", "invalid", "unsupported", "missing from inventory",
    "saved fluid type", "could not be restored", "has no stable type",
    "api is unavailable", "adapter is unavailable",
}

local transientRestoreTokens = {
    "provider is unavailable", "provider unavailable", "provider is still starting",
    -- A Java loader can leave the whole provider absent for this launch. This
    -- is an environment failure, not a failed attempt to restore this recruit.
    "scbridge is not exposed",
    "native bridge protocol mismatch",
    "bridge bootstrap has not run", "bridge is still starting",
    "world is unavailable", "cell is unavailable", "square is not currently loaded",
    "vehicle is not loaded", "spawn_pending",
    "spawn square is unsafe, obstructed, or unloaded",
    "spawn square became unsafe, obstructed, or unloaded",
    rescueData.blocked,
}

local function classifyRestoreFailure(reason)
    local lowered = string.lower(tostring(reason or "unknown restore failure"))
    for _, token in ipairs(transientRestoreTokens) do
        if string.find(lowered, token, 1, true) then return "transient" end
    end
    for _, token in ipairs(permanentRestoreTokens) do
        if string.find(lowered, token, 1, true) then return "permanent" end
    end
    return "retryable"
end

local function restoreDelay(attempts)
    local base = math.max(1, SC.Config.get("restoreIntervalMs"))
    local maximum = math.max(base,
        SC.Config.get("restoreMaximumBackoffMs"))
    return math.min(maximum, base * (2 ^ math.max(0, (attempts or 1) - 1)))
end

local function failRestore(id, entry, reason, current, failureClass)
    entry.reason = tostring(reason or "unknown restore failure")
    entry.failureClass = failureClass or classifyRestoreFailure(entry.reason)
    if entry.failureClass == "transient" then
        -- Provider/bootstrap/world availability is not a destructive restore
        -- attempt. Keep probing at the base cadence so a bridge that finishes
        -- starting can resume without exhausting the actor's retry budget.
        entry.status = "waiting_environment"
        entry.nextAt = current + restoreDelay(1)
        return true
    end
    entry.attempts = (entry.attempts or 0) + 1
    entry.firstAttemptAt = entry.firstAttemptAt or current
    local maximumAttempts = math.max(1,
        SC.Config.get("restoreMaximumAttempts"))
    if entry.failureClass == "permanent" or entry.attempts >= maximumAttempts then
        entry.status = "quarantined"
        entry.nextAt = nil
        entry.quarantinedAt = current
        SC.Diagnostics.report("persistence", id, "restore record quarantined", entry.reason)
        return false
    end
    entry.status = "retrying"
    entry.nextAt = current + restoreDelay(entry.attempts)
    return true
end

-- Only the last restore attempt can say that a loaded resting spot was
-- blocked. A saved leg marker alone tells us nothing about a current wait.
function persistence.hasBlockedPatient()
    local handover = SC.Handover
    for id, entry in pairs(pending) do
        local saved = entry.record
        if entry.bucket == "companions" and entry.status == "waiting_environment"
            and entry.failureClass == "transient" and entry.spawnTicket == nil
            and entry.remoteToken == nil and not entry.handover
            and saved and saved.id == id and saved.recruited == true and not saved.factionId
            and saved.rescueLeg and not saved.sendAway and not saved.turning
            and finite(saved.vitals.health, 0) > 0 and finite(saved.vitals.overallHealth, 0) > 0
            and string.find(entry.reason or "", rescueData.blocked, 1, true)
            and SC.Registry.byId(id) == nil
            and (not handover or handover.retired and handover.retired(id, true) == false) then
            return true
        end
    end
    return false
end

function persistence.pendingStrangerCount()
    local strangers, count = SC.PeopleStrangers, 0
    if strangers then
        for id, entry in pairs(pending) do
            if not SC.Registry.byId(id) and strangers.is(entry.record) then count = count + 1 end
        end
    end
    return count
end

function persistence.restorePulse(player)
    for id,entry in pairs(pending) do
        if handoverExcluded(id) then
            local cancelled=not entry.spawnTicket or SC.Actor.cancelSpawn(entry.spawnTicket)
            if cancelled then pending[id]=nil end
        end
    end
    local current = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    local processed = 0
    local maximum = SC.Config.get("restorePerPulse")
    for _, id in ipairs(pendingOrder) do
        local entry = pending[id]
        if entry ~= nil and not handoverExcluded(id) and entry.remoteToken == nil and entry.status ~= "quarantined" and processed < maximum
            and current >= (entry.nextAt or 0) then
            local active = SC.Registry.byId(id)
            local strangers = SC.PeopleStrangers
            local finished = active == nil and strangers and strangers.is(entry.record)
                and SC.People and SC.People.namedPersonFinished(entry.record)
            local departure = active == nil and not finished and strangers
                and strangers.pendingDeparture(entry.record, player)
            if finished or departure then
                processed = processed + 1
                if cancelEntryTicket(id, entry, "stranger departure") and pending[id] == entry
                    and SC.Registry.byId(id) == nil then
                    persistence.cancelPendingSave("stranger departure")
                    pending[id] = nil
                    if departure then strangers.notePendingLeft(entry.record, departure) end
                end
            elseif active ~= nil then
                -- A registered record only counts as recovered when it is a healthy
                -- active actor. An inactive/removal-pending record means native
                -- cleanup has not finished, so keep the recovery entry (and never
                -- spawn a duplicate) until the cleanup owner resolves it (R2-02).
                local awaitingCleanup = type(active.runtime) == "table"
                    and (active.runtime.inactive == true
                        or active.runtime.removalPending == true)
                if not awaitingCleanup then pending[id] = nil end
            elseif entry.vehicle == true then
                processed = processed + 1
                local imported, reason = importVehicleRecord(entry.record)
                if imported then
                    pending[id] = nil
                else
                    failRestore(id, entry, reason, current)
                end
            else
                processed = processed + 1
                if entry.spawnTicket ~= nil then
                    local actor, result = SC.Actor.pollSpawn(entry.spawnTicket)
                    if actor ~= nil then
                        postCommittedRestore(actor, entry.record)
                        entry.spawnTicket = nil
                        pending[id] = nil
                    elseif result == "spawn_pending" then
                        entry.reason = result
                        entry.failureClass = "transient"
                    else
                        entry.spawnTicket = nil
                        failRestore(id, entry, result, current)
                    end
                else
                    local square, reason = squareFor(entry.record)
                    if square == nil then
                        entry.nextAt = current + SC.Config.get("restoreIntervalMs")
                        entry.reason = reason or "saved square is not currently loaded"
                        entry.failureClass = "transient"
                        entry.status = "waiting_environment"
                    else
                        local saved = entry.record
                        local actor, result, ticket = persistence.restoreAt(saved, square)
                        if actor ~= nil then
                            pending[id] = nil
                        elseif result == "spawn_pending" and ticket ~= nil then
                            entry.spawnTicket = ticket
                            entry.reason = result
                            entry.failureClass = "transient"
                            entry.status = "spawn_pending"
                        else
                            failRestore(id, entry, result, current)
                        end
                    end
                end
            end
        end
    end
    return processed, persistence.pendingCount()
end

function persistence.restore(player)
    if remoteArrival then return false, "remote_arrival_transaction_pending" end
    restoreCommitted = false
    restoreFailureReason = "restore is in progress"
    local store, storeReason = worldData()
    if store == nil then
        restoreFailureReason = storeReason
        return false, storeReason
    end
    local readOk, document = pcall(function() return store.document end)
    if not readOk then
        restoreFailureReason = "save document cannot be read: " .. tostring(document)
        return false, restoreFailureReason
    end
    if document == nil then
        local cancelled, cancelReason = preparePendingCancellation("empty-document restore")
        if not cancelled then
            saveBlockedReason = cancelReason
            restoreFailureReason = cancelReason
            return false, cancelReason
        end
        if store.peopleJournal ~= nil and SC.People then
            local restored, reason = SC.People.restore(nil)
            if not restored then
                saveBlockedReason = reason
                restoreFailureReason = reason
                return false, reason
            end
        end
        pending, pendingOrder = {}, {}
        quarantined = { companions = {}, factionActors = {}, subsystems = {} }
        lastDocument = nil
        saveBlockedReason = nil
        restoreCommitted = true
        restoreFailureReason = nil
        notifyRestored()
        return true, "no LivingFellows save document"
    end
    if type(document) ~= "table"
        or document.schema ~= SC.Identity.saveSchema
        or type(document.companions) ~= "table" then
        return blockSave(document, "SC_WorldV1 has an unsupported or invalid schema")
    end

    -- Prove that the complete raw envelope is preservable before any subsystem
    -- receives state. Subsystem validators never see caller-owned save tables.
    local restoreSource = SC.FolkSaves and SC.FolkSaves.restoreView(document) or document
    local candidateDocument, documentReason = stableCopy(restoreSource,
        documentDepthLimit(), documentEntryLimit(), "$")
    if candidateDocument == nil then
        return blockSave(document, "SC_WorldV1 cannot be preserved completely: "
            .. tostring(documentReason))
    end
    if type(candidateDocument.companions) ~= "table" then
        return blockSave(document, "SC_WorldV1 companions bucket is malformed")
    end
    if candidateDocument.factionActors ~= nil
        and type(candidateDocument.factionActors) ~= "table" then
        return blockSave(document, "SC_WorldV1 factionActors bucket is malformed")
    end
    -- Unreleased home-trip saves omitted actor order revisions while retaining
    -- the same revision in their active mission roster. Recover only that
    -- coherent active-home evidence; a present revision or a changed order wins.
    do
        local trip = candidateDocument.expedition
        if type(trip) == "table" and trip.schema == 9 and type(trip.scout) == "table"
            and trip.scout.kind == "home" and (trip.scout.phase == "inbound" or trip.scout.phase == "awaiting_player")
            and type(trip.commandSerials) == "table" and type(trip.survivors) == "table"
            and type(trip.roster) == "table" and #trip.roster >= 1 and #trip.roster <= 4 then
            local known,survivors,coherent = {},{},true
            for _,id in ipairs(trip.roster) do
                if not SC.Registry.isValidId(id) or known[id] then coherent = false end
                known[id] = true
            end
            for _,id in ipairs(trip.survivors) do
                if not known[id] or survivors[id] then coherent = false end
                survivors[id] = true
            end
            for _,id in ipairs(trip.roster) do
                local saved = candidateDocument.companions[id]
                local order = type(saved) == "table" and saved.order
                local serial = trip.commandSerials[id]
                if coherent and survivors[id] and type(saved) == "table" and saved.id == id
                    and type(order) == "table" and order.commandSerial == nil
                    and (order.current == "follow" or order.current == "regroup")
                    and type(serial) == "number" and serial == math.floor(serial)
                    and serial >= 0 and serial <= 10000000 then order.commandSerial = serial end
            end
        end
    end

    excludeHandoverRecords(candidateDocument)
    local repairedKnox = repairLegacyKnoxCohort(candidateDocument)
    if repairedKnox > 0 then
        SC.Diagnostics.report("persistence", nil,
            "repaired fabricated companion infection cohort",
            tostring(repairedKnox) .. " wound-free companions")
    end

    local current = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    local candidatePending, candidateOrder = {}, {}
    local candidateQuarantine = { companions = {}, factionActors = {}, subsystems = {} }
    local function quarantineRecord(bucket, id, raw, reason, path)
        candidateQuarantine[bucket][id] = {
            raw = raw, reason = tostring(reason), path = path,
            firstSeenAt = current,
        }
        SC.Diagnostics.report("persistence", id, "save record quarantined", reason)
    end

    -- Validate both actor buckets before invoking subsystem restore. Mixed
    -- string/numeric keys are deterministic and invalid keys enter quarantine
    -- instead of reaching table.sort's incomparable-key failure.
    local seenIds, factionCandidates = {}, {}
    local nativeOwners,nativeConflicts = {},{}
    local function inspectNativeIds(nodes, ownerId)
        for _,node in ipairs(type(nodes) == "table" and nodes or {}) do
            if type(node) == "table" then
                local nativeId = finite(node.nativeId,nil)
                if nativeId ~= nil then
                    local previous = nativeOwners[nativeId]
                    if previous then nativeConflicts[previous],nativeConflicts[ownerId] = true,true
                    else nativeOwners[nativeId] = ownerId end
                end
                inspectNativeIds(node.children,ownerId)
                inspectNativeIds(node.weaponParts,ownerId)
            end
        end
    end
    for id,saved in pairs(candidateDocument.companions) do
        if type(saved) == "table" and type(saved.inventory) == "table"
            and saved.inventory.preserveNativeIds == true then inspectNativeIds(saved.inventory.roots,id) end
    end
    for _, id in ipairs(sortedKeys(candidateDocument.companions)) do
        seenIds[id] = true
        local clean, reason = validateRecord(id, candidateDocument.companions[id])
        if clean and clean.rescueLeg and not clean.recruited then
            clean, reason = nil, "resident rescue outside faction actors"
        end
        if nativeConflicts[id] then clean,reason = nil,"ambiguous native item identity across saved companions" end
        if clean ~= nil then
            candidatePending[id] = {
                record = clean, nextAt = 0, attempts = 0, status = "pending",
                vehicle = usesVehicleImport(clean),
                raw = candidateDocument.companions[id], bucket = "companions",
            }
            candidateOrder[#candidateOrder + 1] = id
        else
            quarantineRecord("companions", id, candidateDocument.companions[id], reason,
                "$.companions[" .. tostring(id) .. "]")
        end
    end
    local factionActors = candidateDocument.factionActors or {}
    for _, id in ipairs(sortedKeys(factionActors)) do
        if not seenIds[id] then
            local clean, reason = validateRecord(id, factionActors[id])
            if clean ~= nil and type(clean.factionId) == "string" then
                factionCandidates[#factionCandidates + 1] = {
                    id = id, record = clean, raw = factionActors[id],
                }
            else
                quarantineRecord("factionActors", id, factionActors[id],
                    reason or "faction actor has no valid faction reference",
                    "$.factionActors[" .. tostring(id) .. "]")
            end
        else
            quarantineRecord("factionActors", id, factionActors[id],
                "duplicate companion id across save buckets",
                "$.factionActors[" .. tostring(id) .. "]")
        end
    end

    -- Prepare cosmetic identities before subsystem restore or asynchronous
    -- spawning. Household snapshots and recruited records share one allocation.
    local speechPeople = {}
    for _, entry in pairs(candidatePending) do speechPeople[#speechPeople + 1] = entry.record end
    for _, entry in ipairs(factionCandidates) do speechPeople[#speechPeople + 1] = entry.record end
    SC.SpeechColors.prepareFactions(candidateDocument.factions, speechPeople)

    -- Replacing pending work is a checked cancellation boundary. A failed or
    -- throwing cancellation keeps its ticket/record reachable, and no
    -- subsystem restore has run yet.
    local cancelled, cancelReason = preparePendingCancellation("document restore")
    if not cancelled then return blockSave(document, cancelReason) end

    local subsystemDefinitions = SC.SaveSections.definitions()
    for _, definition in ipairs(subsystemDefinitions) do
        local raw = candidateDocument[definition.field]
        if raw ~= nil then
            local called, ok, reason
            local restoreInput, inputReason = stableCopy(raw,
                documentDepthLimit(), documentEntryLimit(),
                "$." .. definition.field)
            if restoreInput == nil then
                called, ok, reason = true, false, inputReason
            elseif definition.owner ~= nil and type(definition.owner.restore) == "function" then
                -- Give the subsystem a disposable working copy. A hostile or
                -- legacy restore adapter may mutate its argument before it
                -- rejects it; quarantine must still retain the accepted raw
                -- envelope byte-for-value.
                called, ok, reason = SC.Call.protected(
                    definition.owner.restore, restoreInput)
            else
                called, ok, reason = true, false, "subsystem restore adapter is unavailable"
            end
            if not called or ok ~= true then
                local failure = tostring(called and (reason or ok) or ok)
                candidateQuarantine.subsystems[definition.field] = {
                    raw = raw, reason = failure,
                    path = "$." .. definition.field, firstSeenAt = current,
                }
                SC.Diagnostics.report(definition.diagnostic, nil,
                    "subsystem save quarantined", failure)
            end
        else
            SC.SaveSections.resetAbsent(definition)
        end
    end

    -- Faction cross-references are checked only after the faction subsystem's
    -- transactional restore has published its accepted groups.
    for _, candidate in ipairs(factionCandidates) do
        local clean, id = candidate.record, candidate.id
        local groupCalled, group = false, nil
        if SC.Factions ~= nil and type(SC.Factions.group) == "function" then
            groupCalled, group = SC.Call.protected(SC.Factions.group, clean.factionId)
        end
        local available = groupCalled and group ~= nil
        if available and clean.rescueLeg then
            available = not candidateQuarantine.subsystems.factions and not candidateQuarantine.subsystems.oddballs
                and rescueData.inDocument(clean, candidateDocument) and rescueData.belongs(clean, group)
                and SC.FolkRescue.seeded(group)
        end
        if available then
            candidatePending[id] = {
                record = clean, nextAt = 0, attempts = 0, status = "pending",
                raw = candidate.raw, bucket = "factionActors",
            }
            candidateOrder[#candidateOrder + 1] = id
        else
            quarantineRecord("factionActors", id, factionActors[id],
                "faction actor references an unavailable faction",
                "$.factionActors[" .. tostring(id) .. "]")
        end
    end

    -- Vehicle import happens only after the full envelope/bucket preflight. A
    -- failed import remains pending and can be re-emitted without loss.
    for _, id in ipairs(candidateOrder) do
        local entry = candidatePending[id]
        if entry ~= nil and entry.vehicle == true then
            local called, imported, importReason = SC.Call.protected(
                importVehicleRecord, entry.record)
            if called and imported == true then
                candidatePending[id] = nil
            else
                entry.reason = tostring(called and importReason or imported)
                entry.status = "pending"
            end
        end
    end

    pending, pendingOrder, quarantined = candidatePending, candidateOrder, candidateQuarantine
    lastDocument = candidateDocument
    saveBlockedReason = nil
    restoreCommitted = true
    restoreFailureReason = nil
    if SC.Oddballs and type(SC.Oddballs.noteMissingRecruited) == "function" then
        for id, entry in pairs(candidatePending) do
            local record = entry.record
            if record.recruited == true and record.folk ~= nil then
                SC.Oddballs.noteMissingRecruited(record.folk, id)
            end
        end
    end

    -- Activation is deliberately outside the import transaction. A pulse
    -- exception cannot turn an accepted raw document into a destructive load
    -- failure or discard its pending records.
    local pulsed, pulseReason = pcall(persistence.restorePulse, player)
    if not pulsed then
        SC.Diagnostics.report("persistence", nil,
            "initial restore pulse failed; imported records retained", pulseReason)
    end
    notifyRestored()
    return true, persistence.pendingCount()
end

function persistence.pendingCount()
    local count = 0
    for _ in pairs(pending) do count = count + 1 end
    return count
end
-- Used only to migrate first-meeting eligibility after the restore transaction.
function persistence.hasWorldHistory()
    if not lastDocument then return false end
    for _ in pairs(lastDocument.companions or {}) do return true end
    for _ in pairs(lastDocument.factionActors or {}) do return true end
    local added = lastDocument.addedFolk
    local actors = type(added) == "table" and added.factionActors
    if type(actors) == "table" then
        for _ in pairs(actors) do return true end
    end
    return false
end

function persistence.pendingPeopleRecord(id)
    local entry = pending[id]
    local record = entry and entry.record
    if record and record.source then
        return { id = record.id, recruited = record.recruited, factionId = record.factionId,
            source = record.source, key = record.key, personStayUntil = record.personStayUntil,
            personRecruitGuarded = record.personRecruitGuarded }
    end
end

function persistence.isPending(id)
    return type(id) == "string" and pending[id] ~= nil
end

-- The saved escort or standoff of someone who hasn't loaded yet, for its
-- status call. A nil owner checks for handle collisions across all add-ons.
function persistence.pendingHold(field, owner, handle)
    for id, entry in pairs(pending) do
        local held = entry.record and entry.record[field]
        if held and held.handle == handle and (owner == nil or held.source == owner) then return held, id end
    end
end

-- A stopped hold must stay stopped even after the history rolls over.
-- Restore uses record, while a save before activation re-emits raw. Replace
-- both without changing the previous document or any unrelated fields.
function persistence.releasePendingHold(field, owner, handle)
    if field ~= "escort" and field ~= "standoff" then return end
    local function replace(source)
        local copy = SC.GameplayUtil.copyShallow(source)
        if field == "escort" then
            copy.escort = SC.PeopleEscort.stoppedCopy(source.escort)
        else
            copy.standoff = nil
        end
        return copy
    end
    for _, entry in pairs(pending) do
        local held = entry.record and entry.record[field]
        if held and held.handle == handle and held.source == owner then
            persistence.cancelPendingSave("add-on hold ended")
            entry.record = replace(entry.record)
            if entry.raw then entry.raw = replace(entry.raw) end
        end
    end
end

-- A story moves someone who isn't in the world right now: only where they are
-- saved, and the spot they were told to keep. Everything they own and remember
-- stays as it was. They come back there when that square loads. Refused while
-- they are being restored, in a car, carried, or held by another owner.
function persistence.movePending(id, at)
    local entry = type(id) == "string" and pending[id] or nil
    local record = entry and entry.record
    if not record or record.recruited ~= true or type(record.position) ~= "table" then return false, "not_waiting" end
    if type(at) ~= "table" or not SC.StableValue.isFinite(at.x) or not SC.StableValue.isFinite(at.y)
        or not SC.StableValue.isFinite(at.z) then return false, "place_invalid" end
    if SC.Registry.byId(id) ~= nil or entry.spawnTicket ~= nil or entry.remoteToken ~= nil
        or entry.status == "quarantined" or entry.vehicle == true or record.vehicle ~= nil
        or record.rescueLeg ~= nil then return false, "busy" end
    local function replace(source)
        local copy = SC.GameplayUtil.copyShallow(source)
        copy.position = { x = math.floor(at.x) + 0.5, y = math.floor(at.y) + 0.5, z = math.floor(at.z) }
        if type(copy.order) == "table" and copy.order.anchor ~= nil then
            copy.order = SC.GameplayUtil.copyShallow(copy.order)
            copy.order.anchor = { x = math.floor(at.x), y = math.floor(at.y), z = math.floor(at.z) }
        end
        return copy
    end
    persistence.cancelPendingSave("story moved a waiting companion")
    entry.record = replace(record)
    if entry.raw then entry.raw = replace(entry.raw) end
    entry.nextAt, entry.status = 0, "pending"
    return true
end

local function ownedFactionRecord(record, id, groupId)
    return type(record) == "table" and record.id == id and record.factionId == groupId
        and (record.recruited == nil or record.recruited == false)
end

-- Visibility for retirement uses the actor's own saved square, before
-- touching the pending record. The inventory never leaves its save owner.
function persistence.pendingFactionPosition(id, groupId)
    local entry = pending[id]
    local quarantine = quarantined.factionActors[id]
    local record = entry and entry.record or quarantine and quarantine.raw
    if not ownedFactionRecord(record, id, groupId) then return nil end
    local position = record.position
    if type(position) ~= "table" or not SC.StableValue.isFinite(position.x)
        or not SC.StableValue.isFinite(position.y) or not SC.StableValue.isFinite(position.z) then return nil end
    return position.x, position.y, position.z
end

-- A story calls this after verifying permanent departure. The exact current
-- member may still be waiting for an unloaded square after a cold reload.
function persistence.retirePendingFactionActor(id, groupId)
    if not SC.Registry.isValidId(id) or type(groupId) ~= "string" then
        return false, "faction_actor_identity_invalid"
    end
    local group = SC.Factions and type(SC.Factions.group) == "function"
        and SC.Factions.group(groupId) or nil
    local memberOwned = false
    for _, member in ipairs(group and group.members or {}) do
        if member.actorId == id then memberOwned = true break end
    end
    if not memberOwned then return false, "faction_actor_owner_changed" end
    if SC.Registry.byId(id) ~= nil or SC.Vehicle and type(SC.Vehicle.contains) == "function"
        and SC.Vehicle.contains(id) then return false, "faction_actor_still_owned" end

    local entry = pending[id]
    local quarantine = quarantined.factionActors[id]
    if quarantined.companions[id] ~= nil
        or entry and (entry.bucket ~= "factionActors" or entry.remoteToken ~= nil
            or entry.handover == true or not ownedFactionRecord(entry.record, id, groupId)
            or entry.raw ~= nil and not ownedFactionRecord(entry.raw, id, groupId))
        or quarantine and not ownedFactionRecord(quarantine.raw, id, groupId) then
        return false, "faction_actor_restore_owner_changed"
    end
    if entry == nil and quarantine == nil then return true, "faction_actor_restore_absent" end

    local cancelled, reason = cancelEntryTicket(id, entry, "faction actor retirement")
    if not cancelled then return false, reason end
    if pending[id] ~= entry or quarantined.factionActors[id] ~= quarantine
        or SC.Registry.byId(id) ~= nil then
        return false, "faction_actor_restore_changed"
    end
    -- A partially staged save might already contain this row. Keep the last
    -- durable document intact and let the caller save the completed story.
    persistence.cancelPendingSave("faction actor retirement")
    pending[id], quarantined.factionActors[id] = nil, nil
    for index = #pendingOrder, 1, -1 do
        if pendingOrder[index] == id then table.remove(pendingOrder, index) end
    end
    return true, "faction_actor_restore_retired"
end

function persistence.pendingRestoreStatus(id)
    local entry = pending[id]
    if entry then
        if entry.spawnTicket ~= nil then return "spawn_pending" end
        return entry.status or "pending"
    end
    if quarantined.companions[id] or quarantined.factionActors[id] then return "quarantined" end
end

-- A pickup may restore only a declared camp candidate under its exact owned
-- secondary map. The ordinary primary-only restore rule stays the default.
function persistence.pickupDepartureAllowed(id, at)
    local journey = SC.PickupJourney
    if not journey or type(journey.canRestore) ~= "function" then return false end
    local okay, allowed = pcall(journey.canRestore, id, at)
    return okay and allowed == true
end

function persistence.pendingCampRecords(baseId)
    local result = {}
    for id, entry in pairs(pending) do
        local resident = SC.BaseLife and SC.BaseLife.resident and SC.BaseLife.resident(id)
        local saved = entry.record
        if resident and resident.baseId == baseId and saved.recruited == true
            and entry.remoteToken == nil and entry.status ~= "quarantined" then
            result[#result + 1] = { id = id, identity = saved.identity,
                position = saved.position, pending = true }
        end
    end
    table.sort(result, function(a, b) return a.id < b.id end)
    return result
end

-- A scheduled capture can precede its controller journal by several frames.
-- Stream the validated saved actor position, not a later moving-car coordinate.
-- This reveals no inventory and grants no restore authority by itself.
function persistence.pendingPickupDriver(id)
    local ctx=SC.PickupService and SC.PickupService.current()
    local entry=type(id)=="string" and pending[id] or nil
    local saved=entry and entry.record
    if not ctx or ctx.driverId~=id or not ctx.restoring or not saved
        or saved.recruited~=true or entry.remoteToken~=nil or entry.status=="quarantined"
        or not SC.ViewSession.reservedFor("pickup",ctx.requestId) then return nil end
    local position=saved.position
    if type(position)~="table" or finite(position.x,nil)==nil or finite(position.y,nil)==nil
        or type(position.z)~="number" or position.z~=math.floor(position.z) or position.z< -32 or position.z>31 then return nil end
    local car=saved.vehicle and saved.vehicle.vehicle
    if not ctx.relinquished and car and tonumber(car.sqlId)~=ctx.carSqlId then return nil end
    return {x=position.x,y=position.y,z=position.z}
end

-- A remote expedition cannot recover its leader until native streaming owns
-- the saved square. Give the loader only the validated tile and survivor
-- identity needed to request that area; keep the inventory, vitals and raw
-- pending record under the normal persistence transaction owner.
function persistence.pendingBootstrap(id)
    if type(id) ~= "string" then return nil end
    local entry = pending[id]
    if entry == nil or entry.vehicle == true or entry.spawnTicket ~= nil
        or entry.remoteToken ~= nil or entry.record.restorePrimaryOnly == true
        or entry.status == "quarantined" then return nil end
    local saved = entry.record
    local position = type(saved) == "table" and saved.position or nil
    local identity = type(saved) == "table" and saved.identity or nil
    if type(position) ~= "table" or type(identity) ~= "table"
        or type(identity.forename) ~= "string"
        or type(identity.surname) ~= "string"
        or (identity.gender ~= "female" and identity.gender ~= "male") then
        return nil
    end
    local x, y, z = finite(position.x, nil),
        finite(position.y, nil), finite(position.z, nil)
    if x == nil or y == nil or z == nil then return nil end
    return {
        id = id,
        x = math.floor(x), y = math.floor(y), z = math.floor(z),
        forename = identity.forename,
        surname = identity.surname,
        female = identity.gender == "female",
    }
end

function persistence.pendingSnapshot()
    local result = {}
    for id, entry in pairs(pending) do
        result[id] = {
            attempts = entry.attempts or 0,
            reason = entry.reason,
            nextAt = entry.nextAt,
            status = entry.status or "pending",
            remoteHeld = entry.remoteToken ~= nil,
            restorePrimaryOnly = entry.record and entry.record.restorePrimaryOnly == true,
            hasSpawnTicket = entry.spawnTicket ~= nil,
            failureClass = entry.failureClass,
            firstAttemptAt = entry.firstAttemptAt,
            quarantinedAt = entry.quarantinedAt,
        }
    end
    return result
end

function persistence.isSubsystemQuarantined(field)
    return quarantined.subsystems[field] ~= nil
end

function persistence.quarantineSnapshot()
    local result = { companions = {}, factionActors = {}, subsystems = {} }
    for _, bucket in ipairs({ "companions", "factionActors", "subsystems" }) do
        for id, entry in pairs(quarantined[bucket]) do
            result[bucket][id] = {
                reason = entry.reason, path = entry.path, firstSeenAt = entry.firstSeenAt,
            }
        end
    end
    for id, entry in pairs(pending) do
        if entry.status == "quarantined" then
            local bucket = entry.bucket
            if bucket ~= "companions" and bucket ~= "factionActors" then
                bucket = entry.record and entry.record.recruited == true
                    and "companions" or "factionActors"
            end
            result[bucket][id] = {
                reason = entry.reason,
                path = "$." .. bucket .. "[" .. tostring(id) .. "]",
                firstSeenAt = entry.quarantinedAt or entry.firstAttemptAt,
                attempts = entry.attempts,
                failureClass = entry.failureClass,
            }
        end
    end
    return result
end

-- Recoverable retirement (LF-01): before the runtime health gate tears down a
-- still-living recruit whose native instance has failed validation past the grace
-- window, durably preserve the companion so a successful native removal cannot
-- silently delete it. A fresh capture is preferred; if the actor is already too
-- broken to capture, fall back to the last verified snapshot taken while it was
-- healthy. With neither available this refuses, so the caller blocks the
-- destructive step rather than reporting a false recovery. The preserved record is
-- placed in the restore-pending queue: the next save keeps it and restorePulse
-- re-spawns it once its square loads and the provider is ready (with the normal
-- attempt/backoff/quarantine ceiling preventing a respawn loop).
-- Repeated-retirement history keyed by stable companion id, independent of the
-- short-lived spawn ticket and NOT reset by a successful construction. It survives
-- the create -> native-failure -> retire cycle so a recurring native fault
-- eventually quarantines instead of respawning forever (R2-02). Cleared only by
-- sustained healthy activation (clearRecoveryHistory) or a game reload.
local recoveryHistory = {}

-- Ensure an id appears exactly once in the ordered pending queue, compacting any
-- stale duplicates a prior recovery cycle left behind.
local function pendingOrderEnsure(id)
    for index = #pendingOrder, 1, -1 do
        if pendingOrder[index] == id then table.remove(pendingOrder, index) end
    end
    pendingOrder[#pendingOrder + 1] = id
end

-- A remote arrival is one short save/detach transaction. Its held records are
-- ordinary pending snapshots; only this runtime lease prevents restoration
-- while the original actors still belong to the secondary view.
do
    local function detached(member)
        if SC.Registry.byId(member.id) ~= nil then return false end
        if SC.Actor.isCompanion and SC.Actor.isCompanion(member.actor) then return false end
        for _,name in ipairs({"isExistInTheWorld", "isAddedToModelManager", "isScheduled"}) do
            local okay,value = invoke(member.actor,name)
            if not okay or value ~= false then return false end
        end
        local okay,square = invoke(member.actor,"getCurrentSquare")
        return okay and square == nil
    end
    local function sameRoster(transaction, actors)
        if #transaction.members ~= #actors then return false end
        for index,member in ipairs(transaction.members) do
            if member.actor ~= actors[index] then return false end
        end
        return true
    end
    local function captureCrew(actors, camp, owner)
        local campUnchanged = SC.HomeTrip and SC.HomeTrip.campUnchanged
        if owner == "camp" then
            campUnchanged = SC.Expedition and SC.Expedition._remoteCampUnchanged
        end
        if type(actors) ~= "table" or #actors < 1 or #actors > 4
            or type(campUnchanged) ~= "function" or not campUnchanged(camp)
            or not SC.Actor or type(SC.Actor.remove) ~= "function" then
            return nil, "remote_arrival_invalid_roster_or_camp"
        end
        local area = camp.arrival
        if owner == "camp" and not copyRestoreCamp(area) then
            return nil, "remote_arrival_invalid_roster_or_camp"
        end
        if SC.Actor.checkBridge then
            local called,ready,reason = pcall(SC.Actor.checkBridge,false)
            if not called or ready ~= true then return nil,reason or "remote_arrival_actor_bridge_unavailable" end
        end
        local members,seen,nativeIds = {},{},{}
        local function exactIds(nodes)
            for _,node in ipairs(nodes or {}) do
                local id = finite(node.nativeId,nil)
                if id == nil or id ~= math.floor(id) or id < -2147483648 or id > 2147483647 or nativeIds[id] then return false end
                nativeIds[id] = true
                if not exactIds(node.children) or not exactIds(node.weaponParts) then return false end
            end
            return true
        end
        for index,actor in ipairs(actors) do
            local id = SC.Registry.idOf(actor)
            local record = id and SC.Registry.byId(id)
            if not record or record.actor ~= actor or record.recruited ~= true or seen[id]
                or not SC.Registry.isActive(actor,id) then return nil,"remote_arrival_member_unavailable" end
            seen[id] = true
            local deadOkay,dead = invoke(actor,"isDead")
            local vehicleOkay,vehicle = invoke(actor,"getVehicle")
            if not deadOkay or dead ~= false or not vehicleOkay or vehicle ~= nil then return nil,"remote_arrival_member_unsettled" end
            if SC.Vehicle and SC.Vehicle.isNativeSeated then
                local seated,car = SC.Vehicle.isNativeSeated(actor)
                if seated or car ~= nil then return nil,"remote_arrival_member_seated" end
            end
            if SC.Lifecycle.has("actor-transfer") then
                local called,ready,reason = pcall(SC.Lifecycle.call, "actor-transfer", actor)
                if not called or ready ~= true then return nil,reason or "remote_arrival_trade_pending" end
            end
            -- Unlike health-gate recovery, arrival never accepts an old
            -- lastStableSnapshot or the fallback in capturePosition().
            local at,positionReason = persistence.noteStablePosition(record)
            if not at then return nil,positionReason or "remote_arrival_position_unverified" end
            if not atRestoreCamp(at, area) then
                return nil,"remote_arrival_member_outside_camp"
            end
            local called,raw,reason = pcall(persistence.captureRecord,record,nil,{preserveNativeIds=true})
            if not called or type(raw) ~= "table" then return nil,reason or raw or "remote_arrival_capture_failed" end
            if type(raw.inventory) ~= "table" or not exactIds(raw.inventory.roots) then return nil,"remote_arrival_native_item_identity_invalid" end
            raw.inventory.preserveNativeIds = true
            local verified = persistence.noteStablePosition(record)
            if not verified or not raw.position or raw.vehicle ~= nil
                or raw.position.x ~= verified.x or raw.position.y ~= verified.y or raw.position.z ~= verified.z then
                return nil,"remote_arrival_fresh_position_required"
            end
            raw.restorePrimaryOnly = true
            if owner == "camp" then raw.restoreCamp = copyRestoreCamp(area) end
            local clean,issue = validateRecord(id,raw)
            if not clean then return nil,issue end
            if pending[id] and pending[id].spawnTicket then return nil,"remote_arrival_spawn_already_pending" end
            members[index] = {id=id,actor=actor,registryRecord=record,raw=raw,record=clean}
        end
        return members
    end
    local function arrivalTradeJournalClear()
        if not SC.Trade then return true end
        if type(SC.Trade.pendingRecoveryCount) ~= "function" then return false end
        local called, count = pcall(SC.Trade.pendingRecoveryCount)
        return called and count == 0
    end

    local function stageDocument(transaction, camp, integration)
        local tradeClear = arrivalTradeJournalClear()
        local captureStarted = remoteSaveClock()
        local members,reason = captureCrew(transaction.actors,camp,transaction.owner)
        recordRemoteSaveTime("capture-crew", captureStarted)
        if not members then return false,reason end
        local controller = transaction.field == "pickup" and SC.PickupService or SC.Expedition
        local finalized,issue = controller.exportRemoteArrival(integration)
        if not finalized then return false,issue end
        local slotOkay,slotId = pcall(function()
            return SCSplitScreenProbe.remoteArrivalSlotSqlId(transaction.token)
        end)
        if not slotOkay or type(slotId) ~= "number" or slotId < 2
            or finalized.slotSqlId ~= slotId then return false,"remote_arrival_slot_identity_invalid" end
        local byId = {}
        for _, member in ipairs(members) do byId[member.id] = member end
        local called,saved,outgoing,store = pcall(saveWorld, {
            transaction = transaction,
            members = members,
            byId = byId,
            finalized = finalized,
            viewSlot = {schema=1,slotSqlId=slotId},
        })
        if not called or saved ~= true then return false,outgoing or saved or "remote_arrival_world_capture_failed" end
        transaction.members,transaction.document,transaction.store = members,outgoing,store
        transaction.byId = byId
        transaction.cleanupSnapshotReusable = tradeClear
        transaction.priorPending = transaction.priorPending or {}
        for _,member in ipairs(members) do
            member.raw = outgoing.companions[member.id]
            if transaction.priorPending[member.id] == nil then transaction.priorPending[member.id] = pending[member.id] or false end
            pendingOrderEnsure(member.id)
            pending[member.id] = {record=member.record,raw=member.raw,bucket="companions",
                nextAt=0,attempts=0,status="remote_arrival_held",remoteToken=transaction.token}
        end
        return true
    end
    function persistence.remoteArrivalDurable(token)
        return remoteArrival~=nil and remoteArrival.token==token and remoteArrival.durable==true
    end

    function persistence.remoteRemovalSnapshot(actor, token)
        local transaction = remoteArrival
        if not token or not transaction or token ~= transaction.token or not transaction.durable
            or not transaction.cleanupSnapshotReusable or transaction.store.document ~= transaction.document
            or not arrivalTradeJournalClear() then return nil end
        local id = SC.Registry.idOf(actor)
        local member = transaction.byId[id]
        local held = pending[id]
        if not member or member.removed or member.actor ~= actor
            or SC.Registry.byId(id) ~= member.registryRecord
            or not held or held.remoteToken ~= token or held.record ~= member.record
            or transaction.document.companions[id] ~= member.raw then return nil end
        -- Use the normalized copy for cleanup recovery. The native receipt
        -- keeps the separate, acknowledged document object.
        return member.record, member.registryRecord
    end
    function persistence.abortRemoteArrival(token)
        if token == nil then return false,"remote_arrival_ticket_required" end
        local transaction = remoteArrival
        if transaction and transaction.token ~= token then return false,"remote_arrival_transaction_mismatch" end
        if transaction and transaction.durable then return false,"remote_arrival_already_durable" end
        if transaction and transaction.deadViewReleased then return false,"remote_arrival_dead_completion_pending" end
        if transaction and transaction.document then
            -- Re-capture the active world rather than reinstating an older
            -- document: the player or another companion may have transferred
            -- items since a failed flush. No native actor has been removed.
            transaction.capturing = true
            local called,saved,reason = pcall(persistence.save,
                type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil)
            transaction.capturing = nil
            if not called or saved ~= true then return false,reason or saved or "remote_arrival_abort_capture_failed" end
        end
        local called,cancelled = pcall(function() return SCSplitScreenProbe.cancelRemoteArrival(token) end)
        if not called or cancelled ~= true then return false,"remote_arrival_cancel_pending:"..tostring(cancelled) end
        if transaction then
            for _,member in ipairs(transaction.members) do
                local entry = pending[member.id]
                if entry and entry.remoteToken == token then
                    pending[member.id] = transaction.priorPending[member.id] or nil
                    for index=#pendingOrder,1,-1 do
                        if pendingOrder[index] == member.id then table.remove(pendingOrder,index) end
                    end
                    if pending[member.id] then pendingOrderEnsure(member.id) end
                end
            end
        end
        remoteArrival = nil
        return true,"remote_arrival_aborted"
    end
    function persistence.commitRemoteArrival(actors,camp,token,integration,owner)
        if owner ~= nil and owner ~= "pickup" and owner ~= "camp" then return false,"remote_arrival_owner_invalid" end
        local field = owner == "pickup" and "pickup" or "expedition"
        if token == nil or type(actors) ~= "table" then return false,"remote_arrival_ticket_required" end
        if remoteArrival and (remoteArrival.token ~= token or remoteArrival.owner ~= owner
            or not sameRoster(remoteArrival,actors)) then
            return false,"remote_arrival_transaction_mismatch"
        end
        if not remoteArrival then
            -- Probe ownership APIs before publishing pending records.
            local controller = field == "pickup" and SC.PickupService or SC.Expedition
            if not SCSplitScreenProbe or not controller
                or not controller.exportRemoteArrival then return false,"remote_arrival_bridge_unavailable" end
            remoteArrival = {token=token,actors=actors,members={},field=field,owner=owner}
        end
        local transaction = remoteArrival
        local performance = SC.Performance
        local frameId
        if owner == "camp" and performance and type(performance.frameId) == "function" then
            frameId = performance.frameId()
        end
        if not transaction.durable then
            local staged,reason = stageDocument(transaction,camp,integration)
            if not staged then
                if not transaction.document then remoteArrival = nil end
                return false,reason
            end
            local flushStarted = remoteSaveClock()
            local called,acknowledged = pcall(function()
                return SCSplitScreenProbe.acknowledgeRemoteArrival(token,SC.Identity.worldSaveKey,transaction.document)
            end)
            recordRemoteSaveTime("native-flush", flushStarted)
            if not called or acknowledged ~= true then return false,"remote_arrival_flush_failed:"..tostring(acknowledged) end
            transaction.durable = true
            notifySaved()
            -- The trade recovery task may run between scheduler frames.
            if frameId ~= nil and transaction.cleanupSnapshotReusable and arrivalTradeJournalClear() then
                transaction.acknowledgedFrame = frameId
            end
        end
        -- Native acknowledgement protects the still-attached crew. Keep
        -- detachment and viewport closure together on the following turn.
        -- Outside the scheduler, world teardown can settle immediately.
        if frameId ~= nil and frameId == transaction.acknowledgedFrame then
            return false,"remote_arrival_detach_next_frame"
        end
        transaction.acknowledgedFrame = nil
        if transaction.store.document ~= transaction.document then return false,"remote_arrival_document_changed" end
        -- Followers first, leader last. A failed native cleanup retains both
        -- the exact lease and frozen snapshots; no replacement is spawned.
        for step=1,#transaction.members do
            local index = step < #transaction.members and step+1 or 1
            local member = transaction.members[index]
            if not member.removed then
                if detached(member) then member.removed = true
                else
                    local called,removed,reason = pcall(SC.Actor.remove,member.actor,transaction.token)
                    if not called or removed ~= true then return false,reason or removed or "remote_arrival_remove_pending" end
                    if SC.Registry.byId(member.id) ~= nil then return false,"remote_arrival_unregister_pending" end
                    member.removed = true
                end
                if member.removed then member.registryRecord = nil end
            end
        end
        return true
    end
    function persistence.completeRemoteArrival(token)
        if token == nil then return false,"remote_arrival_ticket_required" end
        if completedRemoteArrivalToken == token and remoteArrival == nil then return true,"already_complete" end
        local transaction = remoteArrival
        if not transaction or transaction.token ~= token or not transaction.durable then return false,"remote_arrival_not_committed" end
        if type(getSpecificPlayer) ~= "function" or getSpecificPlayer(1) ~= nil
            or SC.ViewSession and SC.ViewSession.owner and SC.ViewSession.owner() ~= nil then return false,"remote_arrival_view_still_owned" end
        for _,member in ipairs(transaction.members) do
            if not member.removed or not detached(member) then return false,"remote_arrival_member_not_detached" end
        end
        for _,member in ipairs(transaction.members) do
            local entry = pending[member.id]
            if entry and entry.remoteToken == token then
                entry.remoteToken,entry.status,entry.nextAt = nil,"pending",0
            end
        end
        completedRemoteArrivalToken,remoteArrival = token,nil
        return true
    end
    -- releaseDeadLeader has already durably retained every exact corpse and
    -- closed its native view. Its unacknowledged live snapshots must never
    -- remain queued for reconstruction after that successful death teardown.
    function persistence.completeDeadRemoteArrival(token, actors, finalized, owner)
        local transaction = remoteArrival
        if owner~=nil and owner~="pickup" and owner~="camp" then return false,"remote_arrival_owner_invalid" end
        local field=owner=="pickup" and "pickup" or "expedition"
        if token == nil or type(actors) ~= "table" or #actors < 1 or #actors > 4 then return false,"remote_arrival_ticket_required" end
        if transaction and (transaction.token ~= token or transaction.owner ~= owner
            or not sameRoster(transaction,actors)) then return false,"remote_arrival_transaction_mismatch" end
        if transaction and transaction.durable and field~="pickup" then return false,"remote_arrival_already_durable" end
        if type(getSpecificPlayer) ~= "function" or getSpecificPlayer(1) ~= nil
            or SC.ViewSession and SC.ViewSession.owner and SC.ViewSession.owner() ~= nil then return false,"remote_arrival_view_still_owned" end
        for _,actor in ipairs(actors) do
            local deadOkay,dead = invoke(actor,"isDead")
            local readyOkay,ready = invoke(actor,"isCorpseReady")
            if not deadOkay or dead ~= true or not readyOkay or ready ~= true then return false,"remote_arrival_corpse_pending" end
        end
        if not transaction then return true,"remote_arrival_no_staging" end
        if field=="pickup" then
            if #actors~=1 or #transaction.members~=1 or type(finalized)~="table" or finalized.schema~=1
                or finalized.state~="idle" or finalized.active~=nil or type(finalized.outcome)~="table"
                or finalized.outcome.result~="driver_lost"
                or finalized.outcome.driverId~=transaction.members[1].id then return false,"remote_arrival_dead_descriptor_invalid" end
        elseif type(finalized) ~= "table" or finalized.state ~= "idle"
                or (finalized.schema ~= 2 and finalized.schema ~= 7)
                or type(finalized.slotSqlId) ~= "number" or finalized.slotSqlId < 2
                or finalized.roster ~= nil or finalized.survivors ~= nil or finalized.leaderId ~= nil
                or finalized.scout ~= nil then return false,"remote_arrival_dead_descriptor_invalid" end
        local idle,reason = stableCopy(finalized,documentDepthLimit(),documentEntryLimit(),"$.remoteArrivalDead")
        if not idle then return false,reason end
        local store,storeReason = worldData()
        if not store or type(store.document) ~= "table" then return false,storeReason or "remote_arrival_document_missing" end
        for _,member in ipairs(transaction.members) do
            if pending[member.id] and pending[member.id].remoteToken ~= token then return false,"remote_arrival_pending_changed" end
        end
        persistence.cancelPendingSave("remote arrival dead completion")
        for _,member in ipairs(transaction.members) do
            -- Drop the exact dead IDs from every retained document, including
            -- a fresh active document installed by a previously failed abort.
            for _,document in ipairs({store.document,transaction.document,lastDocument}) do
                if type(document) == "table" then
                    if type(document.companions) == "table" then document.companions[member.id] = nil end
                    document[field] = idle
                    if field=="pickup" then document.baseWatch=nil end
                    document.viewSlot = {schema=1,slotSqlId=idle.slotSqlId or SC.ViewSession.slotSqlId()}
                end
            end
        end
        transaction.deadViewReleased = true
        -- Corpse chunks are already durable. Flush the installed LF death
        -- outcome too, before releasing snapshots that could otherwise revive
        -- this crew after a crash. Failed writes keep held rows for this retry.
        local flushed,accepted = pcall(function() return SCSplitScreenProbe.flushGlobalModDataForWorldExit() end)
        if not flushed or accepted ~= true then return false,"remote_arrival_dead_flush_failed" end
        for _,member in ipairs(transaction.members) do
            pending[member.id] = nil
            for index=#pendingOrder,1,-1 do
                if pendingOrder[index] == member.id then table.remove(pendingOrder,index) end
            end
        end
        lastDocument,remoteArrival = store.document,nil
        notifySaved()
        return true,"remote_arrival_dead_complete"
    end
end

function persistence.retainForRecovery(record)
    if type(record) ~= "table" or not SC.Registry.isValidId(record.id) then
        return false, "valid_record_required"
    end
    local id = record.id
    local document = select(1, persistence.captureRecord(record))
    if type(document) ~= "table" then
        if record.rescueLeg and not record.recruited then return false, "no_recoverable_snapshot" end
        local snapshot = type(record.runtime) == "table" and record.runtime.lastStableSnapshot or nil
        if type(snapshot) == "table" then document = snapshot end
    end
    if type(document) ~= "table" then return false, "no_recoverable_snapshot" end
    local clean, cleanReason = validateRecord(id, document)
    if clean == nil then return false, cleanReason or "unrecoverable_snapshot" end
    if clean.rescueLeg and not clean.recruited and (clean.factionId ~= record.factionId
        or record.rescueLeg ~= clean.rescueLeg or not rescueData.owned(clean)) then
        return false, "invalid resident rescue owner"
    end
    local bucket = type(clean.factionId) == "string" and "factionActors" or "companions"
    local retirements = (recoveryHistory[id] or 0) + 1
    recoveryHistory[id] = retirements
    local maxRetirements = math.max(1,
        SC.Config.get("recoveryMaxRetirements"))
    -- A companion that keeps failing its native health check shortly after each
    -- successful spawn is quarantined once it exceeds the retirement ceiling: it is
    -- still saved and manually retryable, but restorePulse stops auto-respawning it
    -- so the fault does not loop indefinitely.
    local quarantined = retirements > maxRetirements
    local now = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    pendingOrderEnsure(id)
    pending[id] = {
        record = clean, raw = document, bucket = bucket,
        nextAt = (not quarantined) and 0 or nil, attempts = 0,
        status = quarantined and "quarantined" or "pending",
        quarantinedAt = quarantined and now or nil,
        vehicle = usesVehicleImport(clean), recovered = true, retirements = retirements,
    }
    SC.Diagnostics.report("persistence", id, quarantined
        and "recovery quarantined after repeated native retirement"
        or "recruit retained for recovery after health-gate retirement",
        quarantined and tostring(retirements) or cleanReason)
    return true, quarantined and "quarantined" or "retained"
end

-- Planned dormancy is not a native health failure and must not consume the
-- repeated-retirement quarantine budget.
function persistence.retainForHandover(record)
    if not record or handoverExcluded(record.id) then return false,'successor_owned' end
    local saved,why=persistence.captureRecord(record,nil,{preserveNativeIds=true})
    if not saved then return false,why end
    local clean,reason=validateRecord(record.id,saved)
    if not clean then return false,reason end
    pendingOrderEnsure(record.id)
    pending[record.id]={record=clean,raw=saved,bucket=persistence.recordSaveBucket(record),
        status='pending',nextAt=0,attempts=0,vehicle=usesVehicleImport(clean),handover=true}
    return true
end

-- Sustained healthy activation clears the repeated-retirement history so a single
-- transient dip does not accumulate toward the quarantine ceiling.
function persistence.clearRecoveryHistory(id)
    if type(id) == "string" then recoveryHistory[id] = nil end
end

function persistence.recoveryRetirements(id)
    return type(id) == "string" and (recoveryHistory[id] or 0) or 0
end

function persistence.retry(id)
    if type(id) ~= "string" then return false, "companion id is required" end
    local entry = pending[id]
    if entry ~= nil then
        local cancelled, cancelReason = cancelEntryTicket(id, entry, "manual retry")
        if not cancelled then return false, cancelReason end
        entry.attempts = 0
        entry.firstAttemptAt = nil
        entry.quarantinedAt = nil
        entry.failureClass = nil
        entry.reason = "manual retry"
        entry.status = "pending"
        entry.nextAt = 0
        return true, "retry_scheduled"
    end
    for _, bucket in ipairs({ "companions", "factionActors" }) do
        local quarantine = quarantined[bucket][id]
        if quarantine ~= nil then
            local clean, reason = validateRecord(id, quarantine.raw)
            if clean == nil then return false, reason end
            if clean.rescueLeg and not clean.recruited and (bucket ~= "factionActors"
                or quarantined.subsystems.factions or quarantined.subsystems.oddballs
                or not rescueData.inDocument(clean, lastDocument) or not rescueData.owned(clean)) then
                return false, "invalid resident rescue owner"
            end
            if bucket == "factionActors" and (type(clean.factionId) ~= "string"
                or not SC.Factions or not SC.Factions.group(clean.factionId)) then
                return false, "faction actor references an unavailable faction"
            end
            pending[id] = {
                record = clean, raw = quarantine.raw, bucket = bucket,
                nextAt = 0, attempts = 0,
                status = "pending", reason = "manual retry",
            }
            pendingOrder[#pendingOrder + 1] = id
            quarantined[bucket][id] = nil
            return true, "retry_scheduled"
        end
    end
    return false, "quarantined companion is unavailable"
end

function persistence.retrySubsystem(field)
    local entry = type(field) == "string" and quarantined.subsystems[field] or nil
    if entry == nil then return false, "quarantined subsystem is unavailable" end
    local definition = subsystemDefinition(field)
    local owner = definition and definition.owner or nil
    if owner == nil or type(owner.restore) ~= "function" then
        return false, "subsystem restore adapter is unavailable"
    end
    local restoreInput, copyReason = stableCopy(entry.raw,
        documentDepthLimit(), documentEntryLimit(),
        "$.quarantine.subsystems[" .. tostring(field) .. "]")
    if restoreInput == nil then
        return false, "quarantined subsystem cannot be copied for retry: "
            .. tostring(copyReason)
    end
    -- A retry adapter receives disposable data just like the initial import.
    -- A mutating adapter that rejects or throws must not corrupt the raw value
    -- which remains responsible for lossless passthrough on the next save.
    local called, ok, reason = SC.Call.protected(owner.restore, restoreInput)
    if not called or ok ~= true then
        return false, tostring(called and (reason or ok) or ok)
    end
    quarantined.subsystems[field] = nil
    return true, "subsystem_restored"
end

function persistence.lastDocument()
    return lastDocument
end

function persistence.restoreStatus()
    return restoreCommitted, restoreFailureReason, saveBlockedReason
end

function persistence.prepareReset()
    if SC.Vehicle and type(SC.Vehicle.prepareDriverKeyReset) == "function" then
        local settled, reason = SC.Vehicle.prepareDriverKeyReset()
        if not settled then return false, reason end
    end
    return preparePendingCancellation("persistence reset")
end

function persistence.reset()
    persistence.cancelPendingSave("persistence reset")
    local cancelled, cancelReason = persistence.prepareReset()
    if not cancelled then return false, cancelReason end
    pending = {}
    pendingOrder = {}
    missingOrderNotices = {}
    quarantined = { companions = {}, factionActors = {}, subsystems = {} }
    recoveryHistory = {}
    lastDocument = nil
    saveBlockedReason = nil
    restoreCommitted = false
    restoreFailureReason = "restore has not committed"
    worldStore = nil
    scheduledSaveRetryAt = 0
    remoteArrival,completedRemoteArrivalToken = nil,nil
    return true
end

return persistence
