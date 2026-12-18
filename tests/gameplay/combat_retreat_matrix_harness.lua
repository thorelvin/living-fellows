-- SPDX-License-Identifier: MIT
local matrix = SC_COMBAT_RETREAT_MATRIX
local fixture = assert(LivingFellows.TestFixture)

matrix.targets(fixture, matrix.emit)
matrix.execution(fixture, matrix.emit)

local sections = {}
for section, count in pairs(matrix.counts) do
    sections[#sections + 1] = section .. "=" .. count
end
table.sort(sections)
table.sort(matrix.rows)
SC_TEST_GOLDEN = table.concat(matrix.rows, "\n")
SC_TEST_REPORT = "COMBAT_RETREAT_MATRIX_PASS rows=" .. #matrix.rows .. " " .. table.concat(sections, " ")
