-- SPDX-License-Identifier: MIT

local text, stable = LivingFellows.AddonText, LivingFellows.StableValue
local calls, locale = 0, "EN"
local en = {
    UI_Test_Label = "Sort these supplies",
    UI_Test_Speech = "Bring %10, then %1, then %16.",
    UI_Test_Fallback = "English fallback",
}
local locales = {
    ES = {
        UI_Test_Label = "Clasifica las provisiones",
        UI_Test_Speech = "Trae %16, luego %1, luego %10.",
        UI_Test_NoEnglish = "No tiene entrada en ingles",
    },
    KO = { UI_Test_Speech = "Missing two argument slots %10" },
}
SCBridge = {
    addonEnglishText = function(key)
        calls = calls + 1
        return en[key]
    end,
    addonLocaleText = function(key)
        calls = calls + 1
        local localized = locales[locale]
        return localized and localized[key] or nil
    end,
    addonTextLanguage = function(...)
        assert(select("#", ...) == 0, "native locale token must be a zero-argument call")
        calls = calls + 1
        return locale
    end,
}

assert(text.localeToken() == nil and text.copy("Ordinary authored label", 48) == "Ordinary authored label"
    and text.resolve("Prior saved label", 48) == "Prior saved label" and calls == 0,
    "plain text and a world without translations do not query the native catalog")
assert(stable.addonTextKey({ translate = "UI_Test_Label", ignored = true }) == nil
    and stable.addonTextKey({ translate = "UI_Test_Label" }) == "UI_Test_Label",
    "only exact plain translation boxes survive persistent shape checking")
local labelInput = { translate = "UI_Test_Label" }
local label = text.copy(labelInput, 48)
assert(type(label) == "table" and label ~= labelInput and label.translate == labelInput.translate and label.en == nil,
    "registration copies the raw key without storing resolved text")
labelInput.translate = "UI_Test_NoEnglish"
assert(text.resolve(label, 48) == "Sort these supplies",
    "English fallback is shown when native locale text is missing")
locale = "ES"
assert(text.localeToken() == "ES" and text.resolve(label, 48) == "Clasifica las provisiones",
    "changing the live locale resolves the retained key again")
local rejected, reason = text.copy({ translate = "UI_Test_NoEnglish" }, 48)
assert(rejected == nil and reason == "text_key_not_found",
    "an active locale entry cannot replace missing English registration text")

local line = assert(text.copy({ translate = "UI_Test_Speech" }, 189))
assert(text.resolve(line, 189, true) == "Trae %16, luego %1, luego %10.",
    "translated voice preserves all numbered placeholders for Dialogue")
locale = "KO"
assert(text.resolve(line, 189, true) == "Bring %10, then %1, then %16.",
    "a locale line with mismatched argument slots falls back to validated English")
assert(text.copy({ translate = "UI_Test_Fallback" }, 4) == nil,
    "the English value must fit the caller's text budget")

SC_TEST_REPORT = "ADDON_TEXT_PASS locale_late=true english_required=true fallback=true no_plain_queries=true"
