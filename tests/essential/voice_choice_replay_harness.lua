-- SPDX-License-Identifier: MIT
local fixture = SCVoiceReplay
local SC = LivingFellows
local dialogue = SC.Dialogue
fixture.usePools()

local clean = false
local utility = SC.GameplayUtil
utility.nowMs = function() return 42750 end
utility.idOf = function(actor) return actor.id end
local config = utility.config
utility.config = function(key)
    if key == "profanityEnabled" then return not clean end
    return config(key)
end
SC.LifeEvents = { now = function() return 10 * 86400000 end }
SC.Relationship = { tier = function(state) return state.tier or "cautious" end }

local pools = dialogue._allPoolsForTests()
local cases = {}
local arguments = { "wood pile", "camp watch", "rusty gate", "porch", "old road", "five", "storm", "ninth" }
local function add(label, topic, voice, mood, args, state, excluded, cleanVoice)
    cases[#cases + 1] = {
        label = label, topic = topic, arguments = args, clean = cleanVoice,
        options = { voice = voice, mood = mood, state = state or {}, salt = label, excludedLines = excluded },
    }
end

local samples, variantTopic, twinTopic, twinKey, twinExcluded = {}, nil, nil, nil, nil
for _, topic in ipairs(fixture.sortedKeys(pools)) do
    local specification = pools[topic]
    add("common/" .. topic, topic, "common", "steady", arguments)
    local _, _, placeholders = fixture.poolInfo(specification)
    if not variantTopic and placeholders ~= "" then variantTopic = topic end
    for key, lines in pairs(specification) do
        if key == "registers" then
            for voice, registers in pairs(lines) do
                for mood in pairs(registers) do
                    local name = "register/" .. voice .. "/" .. mood
                    samples[name] = samples[name] or {topic, voice, mood, registers[mood]}
                end
            end
        elseif type(key) == "string" and key ~= "common" and key ~= "all" then
            local name = "key/" .. key
            local archetype = key == "brave" or key == "cautious" or key == "caring" or key == "practical"
            samples[name] = samples[name] or {topic, archetype and key or "practical", not archetype and key or "steady", lines}
        end
    end
    if not twinTopic then
        local available = dialogue._candidatesForTests(specification, "practical", "steady", true)
        for _, line in ipairs(available) do
            if type(line) == "table" and line.clean ~= line[1] then
                twinTopic, twinKey, twinExcluded = topic, line[1], {}
                for _, candidate in ipairs(available) do
                    local key = type(candidate) == "table" and candidate[1] or candidate
                    if key ~= twinKey then twinExcluded[key] = true end
                end
                break
            end
        end
    end
end
for _, name in ipairs(fixture.sortedKeys(samples)) do
    local sample = samples[name]
    local only, excluded = {}, {}
    local lines = type(sample[4]) == "string" and { sample[4] } or sample[4]
    for _, line in ipairs(lines) do only[type(line) == "table" and line[1] or line] = true end
    for _, line in ipairs(dialogue._candidatesForTests(pools[sample[1]], sample[2], sample[3], true)) do
        local key = type(line) == "table" and line[1] or line
        if not only[key] then excluded[key] = true end
    end
    add(name .. "/" .. sample[1], sample[1], sample[2], sample[3], arguments, nil, excluded)
end
assert(variantTopic and twinTopic, "Argument and profanity variants are required")
add("arguments/missing", variantTopic, "common", "steady", {})
add("arguments/alternate", variantTopic, "common", "steady", { "workbench", 4, "window", "stairs", "well" })
add("profanity/on", twinTopic, "common", "steady", arguments, nil, twinExcluded)
add("profanity/off", twinTopic, "common", "steady", arguments, nil, twinExcluded, true)
add("excluded/all", twinTopic, "common", "steady", arguments, nil,
    setmetatable({}, { __index = function() return true end }))
add("layers/trusted", "banter.follow", "common", "steady", arguments, { tier = "trusted" })
add("layers/cautious", "banter.follow", "common", "steady", arguments)
add("topic/missing", "voice.fixture_missing", "common", "steady", arguments)

local function run(workload, trace)
    local actor = { id = "VoiceReplay" }
    local rows = trace and {} or nil
    for _, case in ipairs(workload) do
        clean = case.clean == true
        local line, detail = dialogue.choose(actor, case.topic, nil, case.arguments, case.options)
        if trace then
            local result = detail
            if line then
                if case.label == "profanity/on" or case.label == "profanity/off" then
                    assert(detail.lineKey == twinKey, "Profanity variant did not select the known twin")
                end
                result = "chosen | " .. detail.lineKey .. " | rendered=" .. utility.stableHash(line)
                    .. " | size=" .. detail.poolSize
            end
            rows[#rows + 1] = case.label .. " -> " .. tostring(result)
        end
    end
    dialogue.reset()
    return rows
end

local iterations = SC_DIALOGUE_BENCHMARK_ITERATIONS
if iterations ~= nil then
    assert(type(iterations) == "number" and iterations >= 0 and iterations % 1 == 0)
    local timedLabels = {
        ["common/ambient.dusk"] = true, ["common/banter.follow"] = true,
        ["common/combat.kill"] = true, ["common/gestures.sneeze"] = true,
        ["common/lastwords.health"] = true, ["common/power_night.comment"] = true,
        ["common/terminal.lock.hint.card"] = true, ["common/voice.wood.chop"] = true,
        ["key/stressed/banter.crowd.yield"] = true, ["register/brave/steady/combat.kill"] = true,
        ["arguments/missing"] = true, ["arguments/alternate"] = true,
        ["profanity/off"] = true, ["excluded/all"] = true,
        ["layers/trusted"] = true, ["layers/cautious"] = true,
    }
    local timed = {}
    for _, case in ipairs(cases) do
        if timedLabels[case.label] then timed[#timed + 1] = case end
    end
    assert(#timed == 16, "Incomplete frozen dialogue benchmark workload")
    for _ = 1, iterations do run(timed, false) end
    SC_TEST_REPORT = "BENCH dialogue-choice n=" .. iterations .. " cases=" .. #timed
end
SC_TEST_GOLDEN = table.concat(run(cases, true), "\n")
