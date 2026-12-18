-- SPDX-License-Identifier: MIT
local M = assert(SC_TEST_EXPEDITION_MATRIX)
M.locals = SC_TEST_CAPTURED_LOCALS
M.state()
M.plans()
M.planner()
M.pulse()
M.runtimeGuard()
M.assertGapKeys()
local sections, total = {}, 0
for section, count in pairs(M.counts) do
    total = total + count
    sections[#sections + 1] = section .. "=" .. count
end
table.sort(sections)
assert(#sections >= 6, "the expedition baseline covers all required sections")
SC_TEST_GOLDEN = M.golden()
SC_TEST_REPORT = "EXPEDITION_MATRIX_PASS rows=" .. total .. " " .. table.concat(sections, " ")
