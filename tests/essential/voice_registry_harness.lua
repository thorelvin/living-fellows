-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local dialogue = SC.Dialogue
local function requireResult(expected, reason, ok, actual)
    assert(ok == expected and actual == reason, tostring(ok) .. "/" .. tostring(actual) .. ", expected " .. reason)
end

local topic = "fixture.voice_registry"
local options = { voice = "practical", mood = "steady" }
local actor = {}
SC.GameplayUtil.idOf = function() return "fixture_actor" end
SC.GameplayUtil.nowMs = function() return 12000 end
local function size(value, count, voice)
    local selected = voice and { voice = voice, mood = "steady" } or options
    local actual = dialogue.poolSize(value, actor, nil, selected)
    assert(actual == count, value .. " had " .. actual .. " eligible lines, expected " .. count)
end
local function only(value, expected, omit, voice)
    dialogue.reset()
    local excluded = {}
    for _, key in ipairs(omit or {}) do excluded[key] = true end
    local actual = dialogue.choose(actor, value, nil, { "the shed" },
        { voice = voice or "practical", mood = "steady", excludedLines = excluded })
    assert(actual == expected, tostring(actual) .. " expected " .. expected)
end

local cases = {
    { "", { common = { "Say this." } }, "invalid_dialogue_topic" },
    { topic, 42, "invalid_dialogue_pool" },
    { topic, {}, "invalid_dialogue_pool" },
    { topic, { common = { "" } }, "invalid_dialogue_lines" },
    { topic, { common = { "Here.", [3] = "Hole." } }, "invalid_dialogue_lines" },
    { topic, { common = { { "Say %1.", clean = "Say %2." } } }, "invalid_dialogue_lines" },
    { topic, { common = { { "Say %1.", clean = "Say %1.", custom = {} } } }, "invalid_dialogue_lines" },
    { topic, { common = { { "Say %1.", clean = function() end } } }, "invalid_dialogue_lines" },
    { topic, { common = { string.rep("x", 190) } }, "invalid_dialogue_lines" },
    { topic, { common = { setmetatable({ "Plain text.", clean = "Plain text." }, {}) } }, "invalid_dialogue_lines" },
    { topic, { invented = { "Say this." } }, "invalid_dialogue_voice_key" },
    { topic, { registers = { brave = { invented = { "Say this." } } } }, "invalid_dialogue_lines" },
}
for _, case in ipairs(cases) do
    local checked, reason = dialogue.validateSpecification(case[1], case[2])
    assert(checked == nil and reason == case[3], tostring(reason) .. ", expected " .. case[3])
    requireResult(false, case[3], dialogue.define(case[1], case[2], "Fixture"))
    requireResult(false, case[3], dialogue.extend(case[1], case[2], "fixture.addon"))
end
assert(dialogue.validateSpecification(topic, { common = { string.rep("x", 189) } }))
assert(dialogue.validateSpecification(topic, { common = { { "%1. Yes, %1!", clean = "Yes, %1." } } }))
requireResult(false, "invalid_dialogue_owner", dialogue.define(topic, {}, nil))
requireResult(false, "invalid_dialogue_owner", dialogue.extend(topic, {}, ""))

local extra = {
    common = { "Late addition.", { "Damn, %1.", clean = "Well, %1." } },
    brave = { "Brave addition." }, registers = { brave = { steady = { "Dry addition." } } },
}
requireResult(true, "dialogue_pool_extended", dialogue.extend(topic, extra, "fixture.addon"))
extra.common[1] = "Input changed."
extra.common[2].clean = "Input changed again."
assert(not dialogue.has(topic), "Extending an absent pool changed registration timing")
size(topic, 0)

local definition = { common = { "Original first.", "Original second." }, cautious = { "Original cautious." } }
requireResult(true, "dialogue_pool_registered", dialogue.define(topic, definition, "Fixture"))
definition.common[1] = "Caller replaced the first line."
assert(dialogue._poolForTests(topic).common[1] == "Original first.", "The base specification was not copied")
assert(#dialogue._poolForTests(topic).common == 2, "An extension rewrote the base")
size(topic, 4)
size(topic, 5, "cautious")
size(topic, 6, "brave")
only(topic, "Late addition.", { "Original first.", "Original second.", "Damn, %1." })
only(topic, "Brave addition.", { "Original first.", "Original second.", "Late addition.", "Damn, %1.", "Dry addition." }, "brave")
only(topic, "Dry addition.", { "Original first.", "Original second.", "Late addition.", "Damn, %1.", "Brave addition." }, "brave")
local none, reason = dialogue.choose(actor, topic, nil, { "the shed" },
    { voice = "cautious", mood = "steady", excludedLines = {
        ["Original first."] = true, ["Original second."] = true, ["Original cautious."] = true,
        ["Late addition."] = true, ["Damn, %1."] = true,
    } })
assert(none == nil and reason == "dialogue_recent_exhausted", "An extension leaked across a voice key")

local configure = SC.GameplayUtil.config
SC.GameplayUtil.config = function(key)
    if key == "profanityEnabled" then return false end
    return configure(key)
end
only(topic, "Well, the shed.", { "Original first.", "Original second.", "Late addition." })
SC.GameplayUtil.config = configure

local conflict, errorText = pcall(dialogue.define, topic, { common = { "Replacement." } }, "Other")
assert(not conflict and string.find(errorText, "is owned by Fixture", 1, true), "An unrelated owner replaced a pool")
local builtIn, builtInError = pcall(dialogue.define, "ambient.dusk", { common = { "Replacement." } }, "Other")
assert(not builtIn and string.find(builtInError, "is owned by Dialogue", 1, true), "The built-in pool has no owner")
local originalPrint, reported = print, 0
print = function() reported = reported + 1 end
SC_TEST = false
requireResult(false, "dialogue_topic_owned", dialogue.define(topic, { common = { "Replacement." } }, "Other"))
requireResult(false, "dialogue_topic_owned", dialogue.define(topic, { common = { "Replacement." } }, "Different"))
SC_TEST = true
print = originalPrint
assert(reported == 1, "Repeated conflicts should log once per topic")

for _, duplicate in ipairs({
    { caring = { "Original first." } },
    { caring = { "Brave addition." } },
    { common = { "Another line.", "Another line." } },
    { common = { "Not saved." }, brave = { "Not saved." } },
}) do
    requireResult(false, "dialogue_line_duplicate", dialogue.extend(topic, duplicate, "fixture.second_addon"))
end
requireResult(true, "dialogue_pool_extended", dialogue.extend(topic, { common = { "Not saved." } }, "fixture.second_addon"))
size(topic, 5)
size(topic, 7, "brave")
requireResult(true, "dialogue_pool_registered", dialogue.define(topic, { common = { "New first." } }, "Fixture"))
size(topic, 4)
only(topic, "Not saved.", { "New first.", "Late addition.", "Damn, %1." })

local pending = "fixture.overlapping_voice"
requireResult(true, "dialogue_pool_extended", dialogue.extend(pending, {
    brave = { "Staged overlap.", "Unrelated addition." },
}, "fixture.addon"))
requireResult(true, "dialogue_pool_registered", dialogue.define(pending,
    { common = { "Staged overlap.", "Original." } }, "Fixture"))
assert(dialogue._poolForTests(pending).common[1] == "Staged overlap.", "A staged overlap altered base order")
size(pending, 2)
size(pending, 3, "brave")
only(pending, "Unrelated addition.", { "Staged overlap.", "Original." }, "brave")
requireResult(true, "dialogue_pool_registered", dialogue.define(pending, { common = { "Original." } }, "Fixture"))
only(pending, "Staged overlap.", { "Original.", "Unrelated addition." }, "brave")
size(pending, 1)

local layeredTopic = "banter.follow"
requireResult(true, "dialogue_pool_registered", dialogue.define(layeredTopic, { common = { "Base." } }, "Fixture"))
local builtInLayer = SC.VoiceLayers.lines[layeredTopic][1][1]
requireResult(false, "dialogue_line_duplicate", dialogue.extend(layeredTopic, { common = { builtInLayer } }, "fixture.addon"))
requireResult(true, "dialogue_pool_extended", dialogue.extend(layeredTopic, { common = { "Extension." } }, "fixture.addon"))
SC.LifeEvents = { now = function() return 8 * 86400000 end }
SC.Relationship = { tier = function() return "trusted" end }
size(layeredTopic, 6)
local excluded = { ["Base."] = true, ["Extension."] = true }
local line = dialogue.choose(actor, layeredTopic, nil, {}, { excludedLines = excluded })
assert(type(line) == "string" and line ~= "Base." and line ~= "Extension.", "The voice layer was lost after merging")
