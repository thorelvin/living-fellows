-- SPDX-License-Identifier: MIT
-- Name private Lua functions and state for the test runner to capture at the
-- end of each module's load. Production modules need no test-only exports.
SC_TEST_LOCAL_CAPTURES = {
    ["SCBaseLife.lua"] = "jobScore retireResidentJob transientJobDelay",
    ["SCBaseWork.lua"] = "states auditSorting updateChore",
}
