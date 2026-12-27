-- SPDX-License-Identifier: MIT
-- Lossless ASCII transport keeps Kahlua diagnostics independent of the console code page.
local Dump = {}
SCVoiceTextDump = Dump

local function escape(value)
    value = string.gsub(value, "\\", "\\\\")
    return (string.gsub(value, "[^\032-\126]", function(character)
        return string.format("\\u%04x", string.byte(character))
    end))
end

local function variant(value, where, bytes)
    if type(value) == "string" then return escape(value), "", "" end
    local SC = LivingFellows
    local key = SC and SC.StableValue and SC.StableValue.addonTextKey(value)
    local catalog = key and SC_ADDON_KIT_CATALOG_FOR(key)
    local english = catalog and SC.AddonText.english(value, bytes or 189)
    assert(type(english) == "string", "invalid voice line at " .. where)
    return escape(english), catalog, escape(key)
end

function Dump.add(rows, corpus, topic, voice, index, value, bytes)
    local raw, clean = value, nil
    if type(value) == "table" and value.translate == nil then
        raw, clean = value[1], value.clean
    end
    local where = corpus .. "/" .. topic .. "/" .. voice .. "[" .. index .. "]"
    local rawText, rawFile, rawKey = variant(raw, where, bytes)
    local cleanText, cleanFile, cleanKey = "", "", ""
    if clean ~= nil then cleanText, cleanFile, cleanKey = variant(clean, where .. ".clean", bytes) end
    local fields = { corpus, topic, voice, tostring(index), rawText, clean == nil and "0" or "1", cleanText }
    if rawKey ~= "" or cleanKey ~= "" then
        fields[8], fields[9], fields[10], fields[11] = rawFile, rawKey, cleanFile, cleanKey
    end
    rows[#rows + 1] = table.concat(fields, "\t")
end

function Dump.pool(rows, corpus, topic, voice, lines)
    if type(lines) == "string" or (type(lines) == "table" and lines.translate ~= nil) then
        Dump.add(rows, corpus, topic, voice, 1, lines)
        return
    end
    assert(type(lines) == "table", "invalid voice pool " .. topic .. "/" .. voice)
    for index, line in ipairs(lines) do
        Dump.add(rows, corpus, topic, voice, index, line)
    end
end

function Dump.report(rows)
    local body = #rows > 0 and table.concat(rows, "\n") .. "\n" or ""
    return "VOICE_TEXT_BEGIN\t" .. #rows .. "\n" .. body .. "VOICE_TEXT_END"
end
