-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.StableValue and type(require) == "function" then require "SCStableValue" end

local AddonText = {}
SC.AddonText = AddonText

local translationSeen = false

local function nativeText(method, ...)
    local operation = SCBridge and SCBridge[method]
    if type(operation) ~= "function" then return nil end
    local okay, value = pcall(operation, ...)
    if okay and type(value) == "string" then return value end
end

local function markers(value)
    local slots = {}
    for marker in value:gmatch("%%(%d+)") do slots[tonumber(marker)] = true end
    return slots
end

local function sameMarkers(english, translated)
    local expected, actual = markers(english), markers(translated)
    for slot in pairs(expected) do if not actual[slot] then return false end end
    for slot in pairs(actual) do if not expected[slot] then return false end end
    return true
end

function AddonText.english(value, maximumBytes, lineBreaks)
    local stable = SC.StableValue
    if type(value) == "string" then
        if stable.isAddonText(value, maximumBytes, lineBreaks) then return value end
        return nil
    end
    local key = stable.addonTextKey(value)
    if not key then return nil end
    local text = nativeText("addonEnglishText", key)
    if stable.isAddonText(text, maximumBytes, lineBreaks) then return text end
end

function AddonText.copyShape(value, maximumBytes, lineBreaks)
    local stable = SC.StableValue
    if type(value) == "string" then
        if stable.isAddonText(value, maximumBytes, lineBreaks) then return value end
        return nil, nil, "must be nonblank printable text of at most " .. maximumBytes .. " UTF-8 bytes"
    end
    local key = stable.addonTextKey(value)
    if not key then return nil, nil, "must be printable text or a table with one translate key" end
    return { translate = key }
end

function AddonText.copy(value, maximumBytes, allowPending, lineBreaks)
    local copy, reason, rule = AddonText.copyShape(value, maximumBytes, lineBreaks)
    if not copy then return nil, reason, rule end
    if type(copy) == "string" then return copy end
    local key = copy.translate
    -- Stock loads add-on Lua before the native bridge is exposed. A definition
    -- may queue its defensive copy, but it must validate English before binding.
    if allowPending and not (SCBridge and type(SCBridge.addonEnglishText) == "function") then
        return copy, nil, nil, true
    end
    local english = nativeText("addonEnglishText", key)
    if english == nil or english == "" then
        return nil, "text_key_not_found", "must reference a key with English text (" .. key .. ")"
    end
    if not SC.StableValue.isAddonText(english, maximumBytes, lineBreaks) then
        return nil, nil, "must reference printable English text of at most " .. maximumBytes .. " UTF-8 bytes (" .. key .. ")"
    end
    translationSeen = true
    return copy
end

function AddonText.resolve(value, maximumBytes, preserveSlots, lineBreaks)
    if type(value) == "string" then return value end
    local key = SC.StableValue.addonTextKey(value)
    if not key then return nil end
    translationSeen = true
    local english = AddonText.english(value, maximumBytes, lineBreaks)
    if not english then return nil end
    local current = nativeText("addonLocaleText", key)
    if not SC.StableValue.isAddonText(current, maximumBytes, lineBreaks)
        or preserveSlots and not sameMarkers(english, current) then return english end
    return current
end

-- Authored plain text cannot contain this control byte, so its recent-line
-- IDs cannot collide with translation IDs for the same topic.
function AddonText.identity(value)
    local key = SC.StableValue.addonTextKey(value)
    if key then return string.char(1) .. key end
end

function AddonText.localeToken()
    if not translationSeen then return nil end
    return nativeText("addonTextLanguage")
end

return AddonText
