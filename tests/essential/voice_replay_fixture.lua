-- SPDX-License-Identifier: MIT
-- Trace the registration files in the test loader. No probe is shipped.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
function require() end

local fixture = { owners = {}, batches = {}, longest = 0, keys = {} }
SCVoiceReplay = fixture

SC_TEST_LOCAL_CAPTURES = {
    ["SCBanter.lua"] = "speak",
    ["SCTales.lua"] = "speak",
    ["SCTerminalLockCrew.lua"] = "speak lines hintLines",
}
SC_TEST_LOCAL_PROBES = {}

local function probe(file, before, after)
    SC_TEST_LOCAL_PROBES[file .. ".lua"] = {{ before, after }}
end

local function ownerProbe(file, marker)
    probe(file, marker, marker .. '\nSCVoiceReplay.source = "' .. file .. '"')
end

local conventional = {
    "SCBanter", "SCDowntimeRespect", "SCDowntimeStudy", "SCGestures",
    "SCProduction", "SCQuirks", "SCSceneLines", "SCTales",
}
for _, file in ipairs(conventional) do ownerProbe(file, "local SC = LivingFellows") end
for _, file in ipairs({ "SCDeepBackground", "SCRecall", "SCRecallLines", "SCPowerNight" }) do
    ownerProbe(file, "local SC=LivingFellows")
end
-- The actual write belongs to the delegated module, even when Voice calls it.
ownerProbe("SCWorkVoiceLines", "function Lines.register()")
-- These are the actual call sites used when Downtime initializes.
probe("SCDowntime", "Study.register()\nRespect.register()",
    'SCVoiceReplay.source = "SCDowntimeStudy"\nStudy.register()\n'
        .. 'SCVoiceReplay.source = "SCDowntimeRespect"\nRespect.register()')
probe("SCDialogue", "function Dialogue.has(topic)",
    "SCVoiceReplay.install()\nfunction Dialogue.has(topic)")

function fixture.install()
    local dialogue = SC.Dialogue
    for topic in pairs(dialogue._allPoolsForTests()) do
        fixture.owners[topic], fixture.batches[topic] = "SCDialogue", { "SCDialogue" }
    end
    local key = dialogue.define and "define" or "register"
    local write = dialogue[key]
    dialogue[key] = function(topic, specification, owner)
        local source = assert(fixture.source, "Unattributed voice write " .. tostring(topic))
        -- When available, verify the ownership declared by the registry.
        if key == "define" then
            assert(owner == source or "SC" .. tostring(owner) == source,
                "Voice owner " .. tostring(owner) .. " differs from source " .. source .. " for " .. topic)
        end
        local ok, reason = write(topic, specification, owner)
        assert(ok == true, source .. " refused " .. topic .. ": " .. tostring(reason))
        fixture.owners[topic] = source
        local batch = fixture.batches[topic] or {}
        batch[#batch + 1] = source
        fixture.batches[topic] = batch
        return ok, reason
    end
end

function fixture.sortedKeys(map)
    local keys = {}
    for key in pairs(map) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

function fixture.poolInfo(specification)
    local lists, placeholders, order, twins = {}, {}, {}, 0
    local function observe(text)
        fixture.longest = math.max(fixture.longest, #text)
        for marker in string.gmatch(text, "%%(%d+)") do placeholders[tonumber(marker)] = true end
    end
    local function note(key, lines)
        fixture.keys[key] = true
        if type(lines) == "string" then lines = { lines } end
        lists[#lists + 1] = key .. ":" .. #lines
        for _, line in ipairs(lines) do
            local text = type(line) == "table" and line[1] or line
            observe(text)
            order[#order + 1] = tostring(#text) .. ":" .. text
            if type(line) == "table" then
                twins = twins + 1
                observe(line.clean)
                order[#order + 1] = tostring(#line.clean) .. ":" .. line.clean
            end
        end
    end
    if #specification > 0 then
        note("array", specification)
    else
        for _, key in ipairs(fixture.sortedKeys(specification)) do
            if key == "registers" then
                fixture.keys.registers = true
                local voices = specification.registers
                for _, voice in ipairs(fixture.sortedKeys(voices)) do
                    for _, mood in ipairs(fixture.sortedKeys(voices[voice])) do
                        note("registers." .. voice .. "." .. mood, voices[voice][mood])
                    end
                end
            else
                note(key, specification[key])
            end
        end
    end
    local marks = {}
    for _, marker in ipairs(fixture.sortedKeys(placeholders)) do marks[#marks + 1] = "%" .. marker end
    return table.concat(lists, ","), SC.GameplayUtil.stableHash(table.concat(order)), table.concat(marks, ","), twins
end

local function from(source, action)
    fixture.source = source
    action()
    fixture.source = nil
end

-- Use the real first-use functions. Only speech emission and unrelated world
-- admission checks are stubbed; each authored registration still runs.
function fixture.usePools()
    local dialogue = SC.Dialogue
    local originalSay = dialogue.say
    dialogue.say = function() return true, "Fixture speech" end
    local actor, capture = {}, SC_TEST_CAPTURED_LOCALS
    local time = 13000
    from("SCBanter", function()
        assert(capture.SCBanter.speak(actor, "banter.follow"))
    end)
    from("SCTales", function()
        assert(capture.SCTales.speak({ actor = actor, topic = "tale.open", args = {} }, time))
    end)
    from("SCRecall", function()
        local pick = SC.Recall.pick
        SC.Recall.pick = function()
            return { row = { id = "fixture" }, context = { family = "combat" }, pool = {} }
        end
        assert(SC.Recall.scene(actor))
        SC.Recall.pick = pick
    end)
    from("SCDowntimeStudy", function() assert(SC.DowntimeStudy.register()) end)
    from("SCDowntimeRespect", function() assert(SC.DowntimeRespect.register()) end)
    from("SCGestures", function() SC.Gestures.update(nil, {}, time) end)
    from("SCWorkVoiceLines", function() SC.WorkVoice.cue(nil, "wood_start", nil, time) end)
    from("SCTerminalLockCrew", function()
        local budgetAllows, spendBudget = SC.Banter.budgetAllows, SC.Banter.spendBudget
        SC.Banter.budgetAllows = function() return true end
        SC.Banter.spendBudget = function() end
        local terminal = capture.SCTerminalLockCrew
        for _, moment in ipairs(fixture.sortedKeys(terminal.lines)) do
            assert(terminal.speak({}, actor, moment))
            assert(dialogue.has("terminal.lock." .. moment))
        end
        for _, kind in ipairs(fixture.sortedKeys(terminal.hintLines)) do
            assert(terminal.speak({}, actor, "hint", kind, "314"))
            assert(dialogue.has("terminal.lock.hint." .. kind))
        end
        SC.Banter.budgetAllows, SC.Banter.spendBudget = budgetAllows, spendBudget
    end)
    from("SCPowerNight", function()
        Events = { OnDeviceText = { Add = function() end } }
        assert(SC.PowerNight.install())
    end)
    dialogue.say = originalSay
end
