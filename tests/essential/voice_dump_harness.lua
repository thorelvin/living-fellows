-- SPDX-License-Identifier: MIT
local fixture, dump = SCVoiceReplay, SCVoiceTextDump
local SC = LivingFellows
local rows = {}
local function writeFamily(corpus, topic, pools)
    for _, voice in ipairs(fixture.sortedKeys(pools)) do
        dump.pool(rows, corpus, topic, tostring(voice), pools[voice])
    end
end

fixture.usePools()
local pools = SC.Dialogue._allPoolsForTests()
for _, topic in ipairs(fixture.sortedKeys(pools)) do
    local specification = pools[topic]
    if #specification > 0 then
        dump.pool(rows, "dialogue", topic, "array", specification)
    else
        for _, voice in ipairs(fixture.sortedKeys(specification)) do
            if voice == "registers" then
                local registers = specification.registers
                for _, archetype in ipairs(fixture.sortedKeys(registers)) do
                    for _, mood in ipairs(fixture.sortedKeys(registers[archetype])) do
                        dump.pool(rows, "dialogue", topic, "registers." .. archetype .. "." .. mood,
                            registers[archetype][mood])
                    end
                end
            else
                dump.pool(rows, "dialogue", topic, voice, specification[voice])
            end
        end
    end
end
for _, topic in ipairs(fixture.sortedKeys(SC.VoiceLayers.lines)) do
    dump.pool(rows, "dialogue", topic, "layers", SC.VoiceLayers.lines[topic])
end

-- These authored encounters speak directly as well as through Dialogue.
-- Retain the distinct story and gameplay assertions in their own harnesses.
for _, name in ipairs({ "Bitten", "Dads", "Firecracker", "GunShop", "Hitchhiker", "Preacher", "Soldier" }) do
    writeFamily("folk", name, SC["Oddball" .. name].LINES)
end
for _, name in ipairs(fixture.sortedKeys(SC.OddballDads.JOKES)) do
    for index, pair in ipairs(SC.OddballDads.JOKES[name]) do
        dump.add(rows, "folk", "Dads", "joke." .. name .. ".setup", index, pair[1])
        dump.add(rows, "folk", "Dads", "joke." .. name .. ".punch", index, pair[2])
    end
end
writeFamily("folk", "Preacher.reading", SC.OddballPreacher.READINGS)
writeFamily("folk", "Preacher.sermon", SC.OddballPreacher.SERMONS)
writeFamily("folk", "Soldier.player", SC.OddballSoldier.PLAYER_LINES)
dump.add(rows, "folk", "Hitchhiker", "letter", 1, SC.OddballHitchhiker.LETTER)
SC_TEST_REPORT = dump.report(rows)
