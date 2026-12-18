-- SPDX-License-Identifier: MIT
local matrix, f = assert(SC_COMBAT_ACTION_MATRIX), LivingFellows.TestFixture
matrix.executeOffers(f, matrix.emit)
matrix.updateStages(f, matrix.emit)
matrix.outsideReaders(f, matrix.emit)
matrix.gaps(f, matrix.emit)
for _, name in ipairs({ "execute", "offers", "update", "outside", "doctrine", "gap" }) do
    assert((matrix.counts[name] or 0) > 0, "combat action matrix missing " .. name)
end
table.sort(matrix.rows)
SC_TEST_GOLDEN = table.concat(matrix.rows, "\n")
SC_TEST_REPORT = "COMBAT_ACTION_MATRIX_PASS rows=" .. #matrix.rows
