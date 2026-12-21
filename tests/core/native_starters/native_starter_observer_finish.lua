-- SPDX-License-Identifier: MIT
assert(not SC_TEST_GOLDEN, "this group already owns a fixture golden")
local trace, rows = SC_TEST_K0_TRACE()
SC_TEST_GOLDEN = trace
local report = "K0_NATIVE_TRACE_PASS rows=" .. rows
SC_TEST_REPORT = SC_TEST_REPORT and (SC_TEST_REPORT .. "\n" .. report) or report
