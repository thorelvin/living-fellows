-- SPDX-License-Identifier: MIT
-- What an add-on decides about a spawned person's body, beyond clothes: named
-- mod data, a lower leg wound that heals, and a limp that doesn't (API 1.1).
-- A broken leg goes through SCPeople, which already handles a story's fracture.
-- All of it is on the person before the arrival or the load is reported.
--
-- record.addonBody = { keys = sorted key names, values = last values that can
--                      be saved, limp = "left" | "right" | nil }

local SC = LivingFellows
SC.AddonBody = SC.AddonBody or {}
local Body = SC.AddonBody

local MAX_KEYS, MAX_KEY_BYTES, MAX_TEXT = 16, 64, 256
-- A table value: three levels, 64 values.
local VALUE_LIMITS = { maxDepth = 2, maxEntries = 64 }
-- The late Knox gait tops out at the same strength. Below this the game blends
-- the limp too faintly to see.
local LIMP = 0.6

local function side(value)
    return value == "left" or value == "right"
end

local function validKey(key)
    if type(key) ~= "string" or #key > MAX_KEY_BYTES or not key:match("^[%a_][%w_%.%-]*$") then return false end
    local prefix = key:sub(1, 3):upper()
    return prefix ~= "LF_" and prefix ~= "SC_"
end

local function shortText(value)
    if type(value) == "string" then return #value <= MAX_TEXT end
    if type(value) == "table" then
        for key, entry in pairs(value) do
            if not shortText(key) or not shortText(entry) then return false end
        end
    end
    return true
end

-- A detached copy, or nil for anything a save can't hold.
local function copyValue(value)
    if value == nil then return nil end
    local copied, result = pcall(SC.StableValue.copyStrict, value, VALUE_LIMITS)
    if not copied or result == nil or not shortText(result) then return nil end
    return result
end

local function copyData(values)
    if type(values) ~= "table" or getmetatable(values) ~= nil then return nil, "modData" end
    local keys, result = {}, {}
    for key, value in pairs(values) do
        if not validKey(key) then return nil, "modData" end
        local copied = copyValue(value)
        if copied == nil then return nil, "modData." .. key end
        keys[#keys + 1], result[key] = key, copied
        if #keys > MAX_KEYS then return nil, "modData" end
    end
    table.sort(keys)
    return keys, result
end

-- { leg = "left" | "right", kind = "cut" | "broken" }, both required.
local function copyWound(request)
    local wound = request.legWound
    if type(wound) ~= "table" or getmetatable(wound) ~= nil then return nil, "legWound" end
    for field in pairs(wound) do
        if field ~= "leg" and field ~= "kind" then
            return nil, type(field) == "string" and "legWound." .. field or "legWound"
        end
    end
    if not side(wound.leg) then return nil, "legWound.leg" end
    if wound.kind ~= "cut" and wound.kind ~= "broken" then return nil, "legWound.kind" end
    -- Nobody can care for a stranger's broken leg, and it can't walk in.
    if wound.kind == "broken" then
        if request.recruited ~= true then return nil, "legWound.kind" end
        if request.how ~= "appear" then return nil, "how" end
        if request.key == nil then return nil, "key" end
    end
    return { leg = wound.leg, kind = wound.kind }
end

-- From a spawn request: a plan, false when the add-on asked for nothing, or
-- nil and the field that was wrong.
function Body.validate(request)
    if request.modData == nil and request.legWound == nil and request.limp == nil then return false end
    local wound, wrong
    if request.legWound ~= nil then
        wound, wrong = copyWound(request)
        if not wound then return nil, wrong end
    end
    if request.limp ~= nil and not side(request.limp) then return nil, "limp" end
    local keys, values = {}, {}
    if request.modData ~= nil then
        keys, values = copyData(request.modData)
        if not keys then return nil, values end
    end
    return { keys = keys, values = values, limp = request.limp, legWound = wound }
end

local function modData(actor)
    local read, data = SC.Call.method(actor, "getModData")
    return read and type(data) == "table" and data or nil
end

local function applyLimp(actor, limp)
    -- The game's own sign: positive favours the left leg, negative the right.
    local gait = limp == "left" and LIMP or limp == "right" and -LIMP or 0
    local called, accepted = SC.Call.method(actor, "setCompanionLimp", gait)
    return called and accepted == true
end

local function applyWound(actor, leg)
    local right = leg == "right"
    local part = actor:getBodyDamage():getBodyPart(right and BodyPartType.LowerLeg_R or BodyPartType.LowerLeg_L)
    if not part or tostring(part:getType()) ~= (right and "LowerLeg_R" or "LowerLeg_L") then return false end
    -- The second argument is the game's "not from a zombie": no infection roll.
    part:setCut(true, true)
    return part:getCutTime() > 0
end

local function applyKept(actor, body)
    if #body.keys > 0 then
        local data = modData(actor)
        if not data then return false end
        for _, key in ipairs(body.keys) do data[key] = copyValue(body.values[key]) end
    end
    return body.limp == nil or applyLimp(actor, body.limp)
end

local function kept(body)
    return #body.keys > 0 or body.limp ~= nil
end

-- A new arrival, before it is registered.
function Body.arrive(actor, input, plan)
    if not plan then return true end
    local body = { keys = plan.keys, values = plan.values, limp = plan.limp }
    if not applyKept(actor, body) then return false end
    local wound = plan.legWound
    if wound and wound.kind == "cut" and not applyWound(actor, wound.leg) then return false end
    if kept(body) then input.addonBody = body end
    return true
end

-- For the save. Another mod may have changed a value since. One that can't be
-- saved keeps the last that could, and a removed one stays removed.
function Body.savedData(record)
    local body = record.addonBody
    if type(body) ~= "table" then return nil end
    local data = record.actor and modData(record.actor)
    local keys, values = {}, {}
    for index, key in ipairs(body.keys) do
        keys[index] = key
        if data then
            if data[key] == nil then body.values[key] = nil
            else
                local current = copyValue(data[key])
                if current ~= nil then body.values[key] = current end
            end
        end
        values[key] = copyValue(body.values[key])
    end
    return { keys = keys, values = values, limp = body.limp }
end

-- nil for a save without any of this, false for a damaged one.
function Body.validateSaved(saved)
    if saved == nil then return nil end
    if type(saved) ~= "table" or type(saved.keys) ~= "table" or type(saved.values) ~= "table"
        or saved.limp ~= nil and not side(saved.limp) then return false end
    local keys, values, seen = {}, {}, {}
    for index, key in ipairs(saved.keys) do
        if index > MAX_KEYS or not validKey(key) or seen[key] then return false end
        seen[key], keys[index] = true, key
        if saved.values[key] ~= nil then
            values[key] = copyValue(saved.values[key])
            if values[key] == nil then return false end
        end
    end
    return { keys = keys, values = values, limp = saved.limp }
end

-- A saved person, before it is registered.
function Body.restore(actor, input, saved)
    local body = Body.validateSaved(saved)
    if body == nil then return true end
    if not body or not applyKept(actor, body) then return false end
    input.addonBody = body
    return true
end

-- lf.people.setLimp: "left", "right" or "none", for the add-on's own person.
function Body.setLimp(owner, id, value)
    if value ~= "none" and not side(value) then return nil, "limp_invalid" end
    local record = type(id) == "string" and SC.Registry.byId(id) or nil
    if not record or record.source ~= owner or not record.actor
        or SC.GameplayUtil.isDead(record.actor) then return nil, "person_not_found" end
    local limp = value ~= "none" and value or nil
    if not applyLimp(record.actor, limp) then return nil, "person_unavailable" end
    local body = record.addonBody or { keys = {}, values = {} }
    body.limp = limp
    record.addonBody = kept(body) and body or nil
    return true
end

function Body.limping(actor)
    local registry = SC.Registry
    local id = registry and registry.idOf and registry.idOf(actor)
    local record = id and registry.byId(id)
    local body = record and record.addonBody
    return body ~= nil and body.limp ~= nil
end

return Body
