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

function Dump.add(rows, corpus, topic, voice, index, value)
    local raw, clean = value, nil
    if type(value) == "table" then
        raw, clean = value[1], value.clean
    end
    assert(type(raw) == "string" and (clean == nil or type(clean) == "string"),
        "invalid voice line at " .. corpus .. "/" .. topic .. "/" .. voice .. "[" .. index .. "]")
    rows[#rows + 1] = table.concat({
        corpus, topic, voice, tostring(index), escape(raw),
        clean == nil and "0" or "1", clean == nil and "" or escape(clean),
    }, "\t")
end

function Dump.pool(rows, corpus, topic, voice, lines)
    if type(lines) == "string" then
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
