-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local locale, profanity = "EN", true
local english = {
    UI_Example_Raw = "Bring %10, %1 and %16. I'm damn sure.",
    UI_Example_Clean = "Bring %10, %1 and %16. I'm sure.",
    UI_Example_Title = "Translation fixture",
    UI_Example_Search = "Repair supplies",
    UI_Example_WrongSlots = "Bring %1.",
}
local spanish = {
    UI_Example_Raw = "Trae %16, %1 y %10. Seguro.",
    UI_Example_Clean = "Trae %16, %1 y %10.",
    UI_Example_OnlySpanish = "Solo en espanol",
}
local translationBridge = {
    addonEnglishText = function(key) return english[key] end,
    addonLocaleText = function(key) return locale == "ES" and spanish[key] or english[key] end,
    addonTextLanguage = function() return locale end,
}
local emitted, notes = {}, {}
SC.VoiceMemory = {
    applies = function() return true end,
    filter = function(actor, topic, lines, keyFor)
        for _, line in ipairs(lines) do
            local key = keyFor(line)
            assert(type(key) == "string" and key:find("UI_Example_", 1, true),
                "translated voice repeat filtering uses the raw key identity")
        end
        return lines
    end,
    note = function(_, _, key) notes[#notes + 1] = key end,
}
local utility = SC.GameplayUtil
local ordinaryConfig = utility.config
utility.config = function(key)
    if key == "profanityEnabled" then return profanity end
    return ordinaryConfig(key)
end
utility.say = function(_, line) emitted[#emitted + 1] = line return true end
local actor = { isAsleep = function() return false end }
local function translation(key) return { translate = key } end
-- Native game order: add-on Lua executes before the bridge is exposed.
SCBridge = nil
local early = assert(SC.API.addon {
    id = "fixture.early", name = translation("UI_Example_Title"), version = "1.0", api = "1.2",
}, "an early translated add-on name queues before the native bridge exists")
local earlyText = translation("UI_Example_Raw")
local earlyVoice = assert(early.voice.define("valid", { common = {
    { earlyText, clean = translation("UI_Example_Clean") },
} }), "a valid startup voice queues until native English can be checked")
earlyText.translate = "UI_Example_OnlySpanish"
local lateRefusal = assert(early.voice.define("missing", { common = {
    translation("UI_Example_OnlySpanish"),
} }), "a well-formed startup key queues before English is available")
local lateSlots = assert(early.voice.define("mismatch", { common = {
    { translation("UI_Example_Raw"), clean = translation("UI_Example_WrongSlots") },
} }))
local bad, earlyReason = early.voice.define("malformed", { common = { { translate = false } } })
assert(not bad and earlyReason == "voice_lines_invalid", "malformed startup boxes still refuse immediately")
local invalidHandle = assert(SC.API.addon {
    id = "fixture.invalid-title", name = translation("UI_Example_OnlySpanish"), version = "1.0", api = "1.2",
})
assert(not invalidHandle.isActive(), "a queued add-on is inactive before seal")

local searches = {}
SC.ApiHost.bindSearch(function(entry)
    searches[entry.id] = entry
    return true
end)
assert(early.supplies.define {
    name = "valid", label = translation("UI_Example_Search"), items = { "Base.NailsBox" },
})
assert(early.supplies.define {
    name = "missing", label = translation("UI_Example_OnlySpanish"), items = { "Base.NailsBox" },
})

SCBridge = translationBridge
local handle = assert(SC.API.addon { id = "fixture.translated", name = "Translation fixture", version = "1.0", api = "1.2" })
local topic = assert(handle.voice.define("late", { common = {
    { translation("UI_Example_Raw"), clean = translation("UI_Example_Clean") },
} }))
local mixed = assert(handle.voice.define("mixed", { common = {
    { "I need %16, %10 and %1.", clean = translation("UI_Example_Clean") },
} }))
local _, reason, field = handle.voice.define("missing", { common = { translation("UI_Example_OnlySpanish") } })
assert(reason == "text_key_not_found" and field == "lines.common[1]", "active-only translations refuse with the line field")
local logs, printBefore = {}, print
print = function(message) logs[#logs + 1] = message end
assert(SC.ApiHost.seal(), "the real Dialogue validator binds untranslated source keys")
print = printBefore
local recorded = table.concat(logs, "\n")
assert(SC.Dialogue.has(earlyVoice) and not SC.Dialogue.has(lateRefusal) and not SC.Dialogue.has(lateSlots),
    "startup translation validation binds only accepted voice definitions")
assert(searches["fixture.early:valid"] and not searches["fixture.early:missing"],
    "startup translation validation binds only accepted Search definitions")
assert(recorded:find("lines.common[1] must reference a key with English text (UI_Example_OnlySpanish) (text_key_not_found)", 1, true)
    and recorded:find("lines.common[1].clean must use the same numbered placeholders", 1, true)
    and recorded:find("fixture.early:missing: label must reference a key with English text", 1, true),
    "seal refusals retain the precise missing and invalid English fields")
local registered = {}
for _, row in ipairs(SC.API.addons()) do registered[row.id] = row.name end
assert(registered["fixture.early"] == "Translation fixture" and not registered["fixture.invalid-title"],
    "the seal resolves valid startup names and drops an add-on with no English name")
local arguments = {}
for i = 1, 16 do arguments[i] = tostring(i) end
assert(SC.Dialogue.say(actor, topic, nil, arguments))
assert(emitted[1] == "Bring 10, 1 and 16. I'm damn sure.", "English is rendered with all native-independent argument slots")
locale, profanity = "ES", false
assert(SC.Dialogue.say(actor, topic, nil, arguments))
assert(emitted[2] == "Trae 16, 1 y 10." and notes[1] == notes[2],
    "changing locale resolves the clean version without changing the saved speech identity")
assert(SC.Dialogue.say(actor, mixed, nil, arguments))
assert(emitted[3] == "Trae 16, 1 y 10.", "a plain original can use a translated clean twin")
SC_TEST_REPORT = "ADDON_TRANSLATED_VOICE_PASS raw_slots=16 clean_twin=true late_locale=true stable_memory=true startup_seal=true"
