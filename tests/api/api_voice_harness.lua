-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local data = SC_TEST_API_VOICE
local first, backup, collision = data.first, data.backup, data.collision
local topic, secondTopic = data.topic, data.secondTopic
local reject = data.reject
local Host, dialogue, banter, utility = SC.ApiHost, SC.Dialogue, SC.Banter, SC.GameplayUtil
local morning = "ambient.morning"
local awake = {
    isDead = function() return false end,
    isAsleep = function(self) return self.asleep == true end,
}
local dead = { getHealth = function() return 0 end }
local found = {
    ["sc-fixture"] = { actor = awake, recruited = true },
    ["sc-dead"] = { actor = dead, recruited = true },
    ["sc-npc"] = { actor = awake, recruited = false },
}
SC.Registry = { byId = function(id) return found[id] end }

local logs, lines = {}, {}
local ordinaryPrint = print
print = function(message) logs[#logs + 1] = message end
utility.say = function(actor, line)
    assert(actor == awake)
    lines[#lines + 1] = line
    return true
end
local hash = 0
utility.stableHash = function() return hash end

local original = dialogue.poolSize(morning, awake)
data.rejectDefinition("voice_placeholder_invalid", "lines.common[1].clean",
    first.voice.define("bad-twin", { common = { { "Look at %1.", clean = "Look at %2." } } }))
reject("voice_line_taken", first.voice.extend(morning, {
    common = { "Morning. We made it through another night." },
}))

assert(#logs == 2 and logs[1] == "[LivingFellows/api] aaa.voice: lines.common[1].clean must use the same numbered placeholders as the original line",
    "bad voice entries log the exact field and rule")
logs = {}
assert(Host.seal())
assert(#logs == 5
    and string.find(logs[1], "aaa.voice 1.0: 3 lines", 1, true)
    and string.find(logs[2], "bbb.voice 1.0: 2 lines", 1, true)
    and string.find(logs[3], "ccc.voice 1.0: voice disabled (voice_line_taken)", 1, true)
    and string.find(logs[4], "ccc.voice 1.0: 0 lines", 1, true)
    and string.find(logs[5], "ddd.voice 1.0: 1 line", 1, true), "seal logs kept lines and rolls back a late collision")
assert(dialogue.poolSize(morning, awake) == original + 3)
assert(dialogue.has(topic) and dialogue.has(secondTopic))
reject("api_sealed", first.voice.extend(morning, { common = { "Too late." } }))
reject("api_unavailable", first.voice.say("sc-fixture", topic, { "shed" }))
SC.State = { active = true }

local added = {
    ["Morning. The county looks almost normal from here."] = 0,
    ["Daylight is a good excuse to count the windows again."] = 0,
    ["Morning. The coffee can wait."] = 0,
}
local basePicks = 0
for index = 0, original + 2 do
    dialogue.reset()
    hash = index
    local line = assert(dialogue.choose(awake, morning))
    assert(line ~= "Edited by caller." and line ~= "Morning. This must be rolled back.")
    if added[line] then added[line] = added[line] + 1 else basePicks = basePicks + 1 end
end
assert(basePicks == original, "each baseline slot remains selectable")
for line, picked in pairs(added) do assert(picked == 1, "extension shares one slot: " .. line) end

SC_TEST_CLOCK = 100000
reject("companion_not_found", first.voice.say("sc-npc", topic, { "shed" }))
reject("companion_not_found", first.voice.say("sc-dead", topic, { "shed" }))
reject("companion_not_found", first.voice.say("sc-unknown", topic, { "shed" }))
-- Someone on an add-on's escort is a person, not a companion, to add-ons.
LivingFellows.PeopleEscort = { isEscorted = function(record) return record == found["sc-fixture"] end }
reject("companion_not_found", first.voice.say("sc-fixture", topic, { "shed" }))
LivingFellows.PeopleEscort = nil
reject("voice_topic_not_public", first.voice.say("sc-fixture", secondTopic, { "shed" }))
reject("voice_topic_not_public", first.voice.say("sc-fixture", "radio_work.banter"))
reject("voice_arguments_invalid", first.voice.say("sc-fixture", topic, { [2] = "shed" }))
reject("voice_arguments_invalid", first.voice.say("sc-fixture", topic, { {} }))
reject("voice_arguments_invalid", first.voice.say("sc-fixture", topic, { math.huge }))
reject("voice_disabled", collision.voice.say("sc-fixture", morning))
awake.asleep = true
reject("speech_unavailable", first.voice.say("sc-fixture", topic, { "shed" }))
awake.asleep = false
reject("voice_arguments_invalid", first.voice.say("sc-fixture", topic))
assert(#lines == 0 and banter.budgetAllows(SC_TEST_CLOCK), "rejections must leave both budgets untouched")

banter.spendBudget(SC_TEST_CLOCK)
reject("speech_limit_reached", first.voice.say("sc-fixture", topic, { "shed" }))
assert(#lines == 0, "a spent native budget holds add-on speech")
local partyGap = utility.config("flavorPartySpeechGapMs")
assert(partyGap < 30000, "fixture uses the production budget below 30 seconds")
SC_TEST_CLOCK = SC_TEST_CLOCK + partyGap
assert(first.voice.say("sc-fixture", topic, { "shed" }) and lines[1] == "Found the damn shed.")
assert(not banter.budgetAllows(SC_TEST_CLOCK), "success consumes native budget")
reject("speech_limit_reached", backup.voice.say("sc-fixture", secondTopic, { "shed" }))

local originalConfig = utility.config
utility.config = function(key)
    if key == "profanityEnabled" then return false end
    return originalConfig(key)
end
SC_TEST_CLOCK = SC_TEST_CLOCK + partyGap
reject("speech_cooldown", first.voice.say("sc-fixture", topic, { "shed" }))
assert(#lines == 1 and banter.budgetAllows(SC_TEST_CLOCK), "only successful speech consumes the add-on budget")
SC_TEST_CLOCK = SC_TEST_CLOCK + (30000 - partyGap)
assert(first.voice.say("sc-fixture", topic, { "shed" }) and lines[2] == "Found the shed.", "clean twin is spoken")

Host.disable(Host.ordered()[1], "voice", "fixture_disabled")
reject("voice_disabled", first.voice.say("sc-fixture", topic, { "shed" }))
assert(not dialogue.has(topic) and dialogue.has(secondTopic), "disable removes only its owner definition")
assert(dialogue.poolSize(morning, awake) == original + 1, "disable refreshes the cached merge")
for index = 0, original do
    dialogue.reset()
    hash = index
    local line = assert(dialogue.choose(awake, morning))
    assert(line == "Morning. The coffee can wait." or not added[line], "disabled owner must not be selected")
end

SC_TEST_CLOCK = SC_TEST_CLOCK + partyGap
assert(backup.voice.say("sc-fixture", secondTopic, { "shed" }) and lines[3] == "Saw the shed.",
    "other add-ons can still speak")
print = ordinaryPrint
print("API_VOICE_PASS public=39 shared_collection=true share=true profanity=true native_budget=true disabled_cleanup=true")
