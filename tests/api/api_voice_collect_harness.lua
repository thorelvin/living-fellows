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

local defined, topic = first.voice.define("finding", {
    common = { { "Found the damn %1.", clean = "Found the %1." } },
})
assert(defined and topic == "aaa.voice:finding", "add-on topics use their owner's namespace")
local secondDefined, secondTopic = backup.voice.define("finding", { common = { "Saw the %1." } })
assert(secondDefined and secondTopic == "bbb.voice:finding", "names are local to each add-on")
reject("voice_topic_taken", first.voice.define("finding", { common = { "That won't replace it." } }))
reject("voice_name_invalid", first.voice.define("bbb.voice:finding", { common = { "That won't take it." } }))

reject("topic_not_public", first.voice.extend("radio_work.banter", { common = { "Internal topic." } }))
reject("invalid_dialogue_lines", first.voice.extend("ambient.morning", { common = { string.rep("x", 190) } }))
reject("dialogue_placeholder_unapproved", first.voice.extend("ambient.morning", { common = { "Notice %1." } }))
reject("voice_key_not_public", first.voice.extend("ambient.morning", { stressed = { "Wrong register." } }))
reject("dialogue_line_duplicate", first.voice.extend("ambient.morning", { common = { "Same.", "Same." } }))
reject("api_inactive", first.voice.say("sc-fixture", topic, { "shed" }))

SC_TEST_API_VOICE = { first = first, backup = backup, collision = collision, topic = topic, secondTopic = secondTopic,
    reject = reject }
