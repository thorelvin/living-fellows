-- SPDX-License-Identifier: MIT
local fixture = SCVoiceReplay
local SC = LivingFellows
local rows = {}
local function phase(name)
    local pools = SC.Dialogue._allPoolsForTests()
    for _, topic in ipairs(fixture.sortedKeys(pools)) do
        local keys, hash, placeholders, twins = fixture.poolInfo(pools[topic])
        local owner = assert(fixture.owners[topic], "No owner for " .. topic)
        rows[#rows + 1] = name .. "/" .. topic .. " -> " .. owner .. " | keys=" .. keys
            .. " | lines=" .. hash .. " | placeholders=" .. placeholders .. " | twins=" .. twins
    end
end

phase("load")
fixture.usePools()
phase("used")
for _, topic in ipairs(fixture.sortedKeys(fixture.batches)) do
    local batch = fixture.batches[topic]
    if #batch > 1 then rows[#rows + 1] = "dup/" .. topic .. " -> " .. table.concat(batch, ",") end
end
rows[#rows + 1] = "specification_keys=" .. table.concat(fixture.sortedKeys(fixture.keys), ",")
rows[#rows + 1] = "longest_line_bytes=" .. fixture.longest
SC_TEST_GOLDEN = table.concat(rows, "\n")
