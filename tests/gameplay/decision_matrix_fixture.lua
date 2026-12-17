-- SPDX-License-Identifier: MIT
-- Capture lexical functions at load time with the stock Lua test runner.
SC_TEST_LOCAL_CAPTURES = {
    ["SCCommands.lua"] = "currentIntent",
    ["SCDecision.lua"] = "DECISION_KINDS safetyTierFor candidateInterval selectWithHysteresis delegate "
        .. "ownerNeedsImmediatePreemption holdOwnedActivityOrPacing leaveDecisionAt",
}
