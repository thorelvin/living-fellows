-- SPDX-License-Identifier: MIT
-- The public Folk data schema runs before the client behavior adapter loads.
LivingFellows = LivingFellows or {}
local SC = LivingFellows

local Definition = { maxAdded = 32 }
SC.FolkDefinition = Definition

local fields = {
    name = true, identity = true, where = true, firstDay = true, moves = true,
    kit = true, voice = true, lines = true, menu = true, canRecruit = true,
}
local identityFields = { forename = true, surname = true, gender = true, outfit = true, extras = true }
local placementFields = { rooms = true, roomContains = true, roadside = true, landmark = true }
local choiceFields = { id = true, label = true, enabled = true, choose = true }
local resultFields = { say = true, stage = true, ask = true, give = true }
local voices = { brave = true, caring = true, cautious = true, practical = true }

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function fieldsFit(value, allowed)
    if not plain(value) then return false end
    for key in pairs(value) do
        if type(key) ~= "string" or not allowed[key] then return false end
    end
    return true
end

local function nonblank(value, limit)
    return type(value) == "string" and #value <= limit and value:find("%S") ~= nil
end

local function printableAscii(value, limit)
    return nonblank(value, limit) and value:find("[^ -~]") == nil
end

local function fitsText(value, limit, printable)
    if not nonblank(value, limit) then return false end
    -- Stock Kahlua indexes Java UTF-16 code units. The authoring limits
    -- count UTF-8 bytes, including four bytes for a supplementary character.
    local remaining = limit
    local highSurrogate = false
    for index = 1, #value do
        local unit = string.byte(value, index)
        if highSurrogate then
            if unit < 0xDC00 or unit > 0xDFFF then return false end
            highSurrogate = false
        elseif printable and (unit < 32 or unit >= 127 and unit <= 159
            or unit == 0x2028 or unit == 0x2029) then
            return false
        elseif unit < 0x80 then
            remaining = remaining - 1
        elseif unit < 0x800 then
            remaining = remaining - 2
        elseif unit < 0xD800 or unit > 0xDFFF then
            remaining = remaining - 3
        elseif unit < 0xDC00 then
            remaining, highSurrogate = remaining - 4, true
        else
            return false
        end
        if remaining < 0 then return false end
    end
    return not highSurrogate
end

local function localId(value)
    return type(value) == "string" and #value <= 47
        and value:match("^[a-z0-9][a-z0-9_%-]*$") ~= nil
end

local function copyList(value, limit, convert)
    if not plain(value) then return nil end
    local copy, count = {}, 0
    for index, entry in pairs(value) do
        if type(index) ~= "number" or index < 1 or index > limit or index ~= math.floor(index) then
            return nil
        end
        local converted = convert(entry)
        if converted == nil then return nil end
        copy[index], count = converted, count + 1
    end
    for index = 1, count do
        if copy[index] == nil then return nil end
    end
    return copy
end

local function itemType(value)
    if type(value) == "string" and #value <= 160 and value:match("^[%w_%-]+%.[%w_%-]+$") then
        return value
    end
end

local function copyItems(value, unique)
    if value == nil then return {} end
    local items = copyList(value, 8, itemType)
    if not items or not unique then return items end
    local seen = {}
    for _, item in ipairs(items) do
        if seen[item] then return nil end
        seen[item] = true
    end
    return items
end

local function copyIdentity(value)
    if not fieldsFit(value, identityFields) or not fitsText(value.forename, 48, true)
        or not fitsText(value.surname, 48, true) or (value.gender ~= "female" and value.gender ~= "male")
        or not fitsText(value.outfit, 160, true) then
        return nil
    end
    local extras = copyItems(value.extras)
    if not extras then return nil end
    return { forename = value.forename, surname = value.surname, gender = value.gender,
        outfit = value.outfit, extras = extras }
end

local function roomName(value)
    if fitsText(value, 160, true) then return value:lower() end
end

local function copyPlacement(where, moves)
    if not fieldsFit(where, placementFields) then return nil end
    local shape, detail
    for key, entry in pairs(where) do
        if shape then return nil end
        shape, detail = key, entry
    end
    if not shape then return nil end
    if moves == "landmark" or moves == "roadside" then
        if shape == moves and detail == true then return { [shape] = true } end
        return nil
    end
    if moves ~= "post" and moves ~= "pace" then return nil end
    if shape ~= "rooms" and shape ~= "roomContains" then return nil end
    local rooms = copyList(detail, 16, roomName)
    if rooms and #rooms > 0 then return { [shape] = rooms } end
end

local function copyLine(value)
    if printableAscii(value, 189) then return value end
end

local function copyLines(value)
    if value == nil then return {} end
    if not plain(value) then return nil end
    local copy, count = {}, 0
    for beat, list in pairs(value) do
        if count >= 16 or not localId(beat) then return nil end
        local lines = copyList(list, 4, copyLine)
        if not lines or #lines == 0 then return nil end
        copy[beat], count = lines, count + 1
    end
    return copy
end

local function optionalCallback(value)
    return value == nil or type(value) == "function"
end

local function copyChoice(value)
    if not fieldsFit(value, choiceFields) or not localId(value.id) or not fitsText(value.label, 48, true)
        or not optionalCallback(value.enabled) or type(value.choose) ~= "function" then
        return nil
    end
    return { id = value.id, label = value.label, enabled = value.enabled, choose = value.choose }
end

local function copyMenu(value)
    if value == nil then return {} end
    local menu = copyList(value, 8, copyChoice)
    if not menu then return nil end
    local ids = {}
    for _, choice in ipairs(menu) do
        if ids[choice.id] then return nil end
        ids[choice.id] = true
    end
    return menu
end

function Definition.copy(value, owner)
    if not fieldsFit(value, fields) or not localId(value.name) or not optionalCallback(value.canRecruit) then
        return nil
    end
    local day = value.firstDay
    if day ~= nil and (type(day) ~= "number" or not (day >= 0 and day < math.huge) or day ~= math.floor(day)) then
        return nil
    end
    local voice = value.voice
    if voice ~= nil and (type(voice) ~= "string" or not voices[voice]) then return nil end

    local identity, where = copyIdentity(value.identity), copyPlacement(value.where, value.moves)
    if not identity or not where then return nil end
    local kit, lines, menu = copyItems(value.kit, true), copyLines(value.lines), copyMenu(value.menu)
    if not kit or not lines or not menu then return nil end
    return {
        id = owner .. ":" .. value.name,
        name = value.name,
        identity = identity,
        where = where,
        firstDay = day,
        moves = value.moves,
        kit = kit,
        voice = voice or "practical",
        lines = lines,
        menu = menu,
        canRecruit = value.canRecruit,
    }
end

function Definition.choiceResult(value, lines)
    if value == nil then return nil end
    if not fieldsFit(value, resultFields) then return nil, "folk_choice_invalid" end
    local say, stage = value.say, value.stage
    if say ~= nil and (not localId(say) or not lines or not lines[say]) then return nil, "folk_choice_invalid" end
    if stage ~= nil and not fitsText(stage, 64, false) then return nil, "folk_choice_invalid" end
    local ask, give = copyItems(value.ask), copyItems(value.give)
    if not ask or not give then return nil, "folk_choice_invalid" end
    return { say = say, stage = stage, ask = value.ask ~= nil and ask or nil,
        give = value.give ~= nil and give or nil }
end

return Definition
