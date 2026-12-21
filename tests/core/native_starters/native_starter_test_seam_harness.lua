-- SPDX-License-Identifier: MIT
local starters = assert(SC_TEST_NATIVE_STARTERS, "the native work test loader must expose the starter seam")
local SC = LivingFellows
assert(not starters.startTrapping and not SC.NativeActions, "reading a missing starter must leave the owner absent")
local actor, intent = {}, {}
local function admit(actualActor, actualIntent)
    assert(actualActor == actor and actualIntent == intent, "starter arguments must retain their identity")
    return true, nil, actualIntent
end
starters.startTrapping = admit
local accepted, reason, result = SC.NativeActions.startTrapping(actor, intent)
assert(accepted and reason == nil and result == intent, "a policy stub preserves the original return shape")

local earlier = SC.NativeActions
local later = function() return false, "native_queue_busy" end
local nextActions = { startTrapping = later }
assert(starters.replace(nextActions) == nextActions, "replacement keeps the fixture module table")
assert(starters.startTrapping == later and earlier.startTrapping == admit,
    "a later fixture phase resolves the current owner instead of holding the old table")
starters.startTrapping = nil
assert(SC.NativeActions.startTrapping == nil and earlier.startTrapping == admit,
    "clearing the seam removes only the current fixture’s starter")
SC_TEST_REPORT = "NATIVE_STARTER_TEST_SEAM_PASS arguments=true returns=true owner_replacement=true"
