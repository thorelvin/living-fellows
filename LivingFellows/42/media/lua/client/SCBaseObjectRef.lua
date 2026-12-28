-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end

SC.BaseObjectRef = SC.BaseObjectRef or {}
local BaseObjectRef = SC.BaseObjectRef

BaseObjectRef.OBJECT_ID_KEY = "LF_BaseObjectId"
local SQUARE_OBJECT_LIMIT = 64

local function finite(value, fallback)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return fallback
    end
    return value
end

local function integer(value, fallback)
    return math.floor(finite(value, fallback or 0))
end

local function cleanText(value, fallback, maximum)
    local result = type(value) == "string" and value or tostring(value or "")
    result = string.gsub(result, "[%c]", "")
    if result == "" then result = fallback or "" end
    maximum = maximum or 64
    if #result > maximum then result = string.sub(result, 1, maximum) end
    return result
end

local function validId(value)
    return type(value) == "string" and #value >= 3 and #value <= 96
        and string.sub(value, 1, 7) == "object:"
end

local function utilityFor(context)
    return type(context) == "table" and context.utility or SC.GameplayUtil
end

local function position(value, utility)
    if type(value) == "table" and finite(value.x, nil) ~= nil
        and finite(value.y, nil) ~= nil then
        return {
            x = integer(value.x, 0), y = integer(value.y, 0), z = integer(value.z, 0),
        }
    end
    if not utility or not value then return nil end
    local x, y, z = utility.position(value)
    if x == nil or y == nil then
        local square = utility.squareOf(value)
        x, y, z = utility.position(square)
    end
    if x == nil or y == nil then return nil end
    return { x = integer(x, 0), y = integer(y, 0), z = integer(z, 0) }
end

function BaseObjectRef.validId(value)
    return validId(value)
end

function BaseObjectRef.serial(value)
    if not validId(value) then return nil end
    return finite(string.match(value, "^object:(%d+)$")
        or string.match(value, "^object:%-?%d+:%-?%d+:%-?%d+:(%d+)$"), nil)
end

function BaseObjectRef.signature(object, context)
    local utility = utilityFor(context)
    if not utility or not object then return nil end
    local objectName, objectNameOk = utility.call(object, "getObjectName")
    local sprite, spriteOk = utility.call(object, "getSprite")
    local spriteName, spriteNameOk
    if spriteOk then spriteName, spriteNameOk = utility.call(sprite, "getName") end
    local container, containerOk = utility.call(object, "getContainer")
    local containerType, containerTypeOk
    if containerOk then containerType, containerTypeOk = utility.call(container, "getType") end
    return cleanText(table.concat({
        objectNameOk and tostring(objectName) or "",
        spriteNameOk and tostring(spriteName) or "",
        containerTypeOk and tostring(containerType) or "",
    }, "|"), "||", 192)
end

-- Before assigning an identity, read the exact square once. A rebuilt
-- camp document can start its serial over while world objects keep their IDs.
local function occupiedSquareIds(object, point, context)
    local utility = utilityFor(context)
    local square = point and utility.gridSquare(point.x, point.y, point.z)
    if not square then return nil, "object_square_unloaded" end
    local objects, readable = utility.call(square, "getObjects")
    local count = readable and objects and utility.listSize(objects)
    if not count or count < 1 then return nil, "object_square_objects_unavailable" end
    if count > SQUARE_OBJECT_LIMIT then return nil, "object_square_object_limit" end
    local occupied, found = {}, false
    for index = 0, count - 1 do
        local candidate = utility.listGet(objects, index)
        if candidate == object then
            found = true
        elseif candidate then
            local id, reason = BaseObjectRef.identity(candidate, context, false)
            if id then occupied[id] = true
            elseif reason ~= "object_identity_missing" then
                return nil, "object_square_objects_unavailable"
            end
        else
            return nil, "object_square_objects_unavailable"
        end
    end
    if not found then return nil, "object_not_on_square" end
    return occupied
end

function BaseObjectRef.verifyMark(object, reference, context)
    local occupied, reason = occupiedSquareIds(object, reference, context)
    if not occupied then return false, reason end
    if occupied[reference.objectId] then return false, "ambiguous_object_identity" end
    return true
end

function BaseObjectRef.identity(object, context, create, point)
    local utility = utilityFor(context)
    local modData, ok
    if utility then modData, ok = utility.call(object, "getModData") end
    if not ok or type(modData) ~= "table" then
        return nil, "object_mod_data_unavailable"
    end
    local objectId = modData[BaseObjectRef.OBJECT_ID_KEY]
    if validId(objectId) then return objectId end
    if create ~= true then return nil, "object_identity_missing" end
    local allocator = type(context) == "table" and context.allocateId or nil
    if type(allocator) ~= "function" then return nil, "object_identity_allocator_unavailable" end
    point = point or position(object, utility)
    local occupied, reason = occupiedSquareIds(object, point, context)
    if not occupied then return nil, reason end
    objectId = allocator(point, occupied)
    if not validId(objectId) or occupied[objectId] then return nil, "object_identity_allocation_failed" end
    modData[BaseObjectRef.OBJECT_ID_KEY] = objectId
    -- Single-player mutates the authoritative object immediately; multiplayer
    -- builds that expose transmission also receive the persistent identity.
    utility.call(object, "transmitModData")
    return objectId, nil, true
end

function BaseObjectRef.describe(object, context)
    local utility = utilityFor(context)
    local point = position(object, utility)
    local index, ok
    if utility then index, ok = utility.call(object, "getObjectIndex") end
    if not point or not ok or finite(index, nil) == nil or tonumber(index) < 0 then
        return nil
    end
    local objectId, identityReason, allocated = BaseObjectRef.identity(
        object, context, type(context) == "table" and context.createIdentity == true, point)
    if not objectId then return nil, identityReason end
    return {
        x = point.x, y = point.y, z = point.z, objectIndex = integer(index, -1),
        objectId = objectId, objectSignature = BaseObjectRef.signature(object, context),
    }, nil, allocated
end

function BaseObjectRef.copy(reference, target)
    if type(reference) ~= "table" then return nil, "invalid_object_record" end
    target = type(target) == "table" and target or {}
    target.x, target.y, target.z = reference.x, reference.y, reference.z
    target.objectIndex = reference.objectIndex
    target.objectId = reference.objectId
    target.objectSignature = reference.objectSignature
    return target
end

function BaseObjectRef.normalize(reference)
    if type(reference) ~= "table" then return nil end
    local point = position(reference, nil)
    local objectIndex = integer(reference.objectIndex, -1)
    if not point or objectIndex < 0 then return nil end
    return {
        x = point.x, y = point.y, z = point.z, objectIndex = objectIndex,
        objectId = validId(reference.objectId) and reference.objectId or nil,
        objectSignature = type(reference.objectSignature) == "string"
            and cleanText(reference.objectSignature, "", 192) or nil,
    }
end

function BaseObjectRef.resolve(reference, context)
    if type(reference) ~= "table" then return nil, "invalid_object_record" end
    if not validId(reference.objectId) then
        -- Coordinates and a mutable square-list index are not identity. Existing
        -- saves remain readable, but require one explicit re-registration instead
        -- of silently binding camp work to whichever object moved into the slot.
        return nil, "legacy_object_identity_unavailable"
    end
    local utility = utilityFor(context)
    local square = utility and utility.gridSquare(reference.x, reference.y, reference.z) or nil
    if not square then return nil, "object_square_unloaded" end
    local objects, read = utility.call(square, "getObjects")
    local count = read and SC.NativeList.checkedSize(objects)
    if not count then return nil, "object_identity_mismatch", false end
    local found, matches, complete = nil, 0, count <= SQUARE_OBJECT_LIMIT
    for index = 0, math.min(count, SQUARE_OBJECT_LIMIT) - 1 do
        local object = utility.listGet(objects, index)
        local objectId, identityReason = BaseObjectRef.identity(object, context, false)
        if objectId == reference.objectId then
            matches = matches + 1
            found = object
        elseif not objectId and identityReason ~= "object_identity_missing" then
            complete = false
        end
    end
    if matches == 1 then return found, nil, complete end
    if matches > 1 then return nil, "ambiguous_object_identity" end
    return nil, "object_identity_mismatch", complete
end

return BaseObjectRef
