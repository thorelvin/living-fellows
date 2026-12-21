-- SPDX-License-Identifier: MIT
local SC = LivingFellows
assert(SC.Dialogue == nil, "voice add-ons can register during the shared-file window")

local api = SC.API
local function addon(id)
    return assert(api.addon { id = id, name = "Voice fixture", version = "1.0", api = "1.0" })
end

local function reject(expected, ok, reason)
    assert(ok == false and reason == expected, tostring(reason) .. ", expected " .. expected)
end

local function rejectDefinition(expected, path, topic, reason, field)
    assert(topic == nil and reason == expected and field == path,
        tostring(reason) .. " at " .. tostring(field) .. ", expected " .. expected .. " at " .. path)
end

local first, backup, collision = addon("aaa.voice"), addon("bbb.voice"), addon("ccc.voice")
local early = { common = { "Morning. The county looks almost normal from here." } }
assert(first.voice.extend("ambient.morning", early))
early.common[1] = "Edited by caller."
assert(first.voice.extend("ambient.morning", {
    practical = { "Daylight is a good excuse to count the windows again." },
}))
assert(backup.voice.extend("ambient.morning", { common = { "Morning. The coffee can wait." } }))
assert(collision.voice.extend("ambient.morning", { common = { "Morning. This must be rolled back." } }))
assert(collision.voice.extend("ambient.morning", { common = { "Morning. The coffee can wait." } }))

local topic, unexpected = first.voice.define("finding", {
    common = { { "Found the damn %1.", clean = "Found the %1." } },
})
assert(topic == "aaa.voice:finding" and unexpected == nil, "voice definitions return the qualified topic first")
local secondTopic = backup.voice.define("finding", { common = { "Saw the %1." } })
assert(secondTopic == "bbb.voice:finding", "names are local to each add-on")
rejectDefinition("voice_topic_taken", "name", first.voice.define("finding", { common = { "That won't replace it." } }))
rejectDefinition("voice_name_invalid", "name", first.voice.define("bbb.voice:finding", { common = { "That won't take it." } }))
rejectDefinition("voice_name_invalid", "name", first.voice.define("old.dotted", { common = { "Old voice key." } }))
rejectDefinition("voice_key_invalid", "lines.registers", first.voice.define("old_pool", {
    registers = { brave = { steady = { "Old mood key." } } },
}))
local moodVoice = addon("ddd.voice")
assert(moodVoice.voice.extend("combat.kill", { personalityMoods = {
    brave = { steady = { "Keep moving. One less to worry about." } },
} }), "the documented mood pool queues against the public topic")

reject("voice_topic_not_public", first.voice.extend("radio_work.banter", { common = { "Internal topic." } }))
reject("voice_lines_invalid", first.voice.extend("ambient.morning", { common = { string.rep("x", 190) } }))
reject("voice_placeholder_invalid", first.voice.extend("ambient.morning", { common = { "Notice %1." } }))
reject("voice_key_not_public", first.voice.extend("ambient.morning", { stressed = { "Wrong register." } }))
reject("voice_line_taken", first.voice.extend("ambient.morning", { common = { "Same.", "Same." } }))
reject("api_unavailable", first.voice.say("sc-fixture", topic, { "shed" }))

SC_TEST_API_VOICE = { first = first, backup = backup, collision = collision, topic = topic, secondTopic = secondTopic,
    reject = reject, rejectDefinition = rejectDefinition }
