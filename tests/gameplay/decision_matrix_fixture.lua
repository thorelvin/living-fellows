-- SPDX-License-Identifier: MIT
-- Capture lexical functions at load time with the stock Lua test runner.
SC_TEST_LOCAL_CAPTURES = {
    ["SCDecision.lua"] = "safetyTierFor candidateInterval selectWithHysteresis delegate "
        .. "ownerNeedsImmediatePreemption holdOwnedActivityOrPacing leaveDecisionAt",
}
