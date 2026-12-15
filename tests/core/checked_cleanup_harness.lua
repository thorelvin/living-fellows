-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Call = SC.Call
local checks = 0
local function check(condition, message)
    checks = checks + 1
    assert(condition, "checked cleanup " .. checks .. ": " .. message)
end

local oldPrint, oldClock, oldDiagnostics = print, SC_TEST_CLOCK, SC.Diagnostics
local logs = {}
print = function(message) logs[#logs + 1] = message end
SC.Diagnostics = { report = function() error("cleanup should not create a Support issue") end }
SC_TEST_CLOCK = 1000

local actor, receipt = {}, {}
local function accept(owner, middle, value)
    check(owner == actor and middle == nil and value == receipt, "retain nil arguments")
    return true, nil, receipt, nil
end
local result = Call.pack(Call.checked("test", "release", accept, actor, nil, receipt))
check(result.n == 5 and result[1] == true and result[2] == true and result[3] == nil
    and result[4] == receipt and result[5] == nil and #logs == 0, "retain all results and trailing nils")
result = Call.pack(Call.checked("test", "empty", function() end))
check(result.n == 1 and result[1] == true and #logs == 0, "a void result is successful")

local function unavailable()
    return false, "still owned", receipt
end
result = Call.pack(Call.checked("test", "release", unavailable))
check(result.n == 4 and result[1] == true and result[2] == false
    and result[3] == "still owned" and result[4] == receipt, "retain an ownership refusal and its receipt")
check(#logs == 1 and string.find(logs[1], "[cleanup] test release failed: still owned", 1, true),
    "a refusal reaches the normal log")
SC_TEST_CLOCK = 60999
Call.checked("test", "release", unavailable)
check(#logs == 1, "identical scope and label are throttled")
Call.checked("test", "cancel", unavailable)
Call.checked("other", "release", unavailable)
check(#logs == 3, "label and subsystem distinguish failures")
SC_TEST_CLOCK = 61000
Call.checked("test", "release", unavailable)
check(#logs == 4, "the same failure can log again after cooldown")

local function idle()
    return false
end
local function settled()
    return false, "not_owned"
end
result = Call.pack(Call.checkedUnless("test", "idle", false, idle))
check(result.n == 2 and result[1] == true and result[2] == false and #logs == 4,
    "known idle false keeps its exact return tuple")
Call.checkedUnless("test", "settled", "not_owned", settled)
Call.checkedUnless("test", "settled", { not_owned = true }, settled)
check(#logs == 4, "an expected reason is silent")
Call.checkedUnless("test", "wrong reason", false, settled)
check(#logs == 5 and string.find(logs[5], "wrong reason failed: not_owned", 1, true),
    "the nil-only exemption preserves unexpected reason diagnostics")
Call.checked("test", "unexpected bare false", idle)
check(#logs == 6 and string.find(logs[6], "unexpected bare false failed: returned false", 1, true),
    "a bare refusal without an exemption logs")

local function throws()
    error("not_owned", 0)
end
local direct = Call.pack(pcall(throws))
result = Call.pack(Call.checkedUnless("test", "throws", "not_owned", throws))
check(direct.n == result.n and result[1] == false and result[2] == direct[2],
    "an exception keeps the native pcall tuple")
check(#logs == 7 and string.find(logs[7], "throws failed: not_owned", 1, true),
    "a thrown error always logs, even if it matches the expected reason")

print, SC_TEST_CLOCK, SC.Diagnostics = oldPrint, oldClock, oldDiagnostics
SC_TEST_REPORT = "CHECKED_CLEANUP_PASS checks=" .. checks

