-- SPDX-License-Identifier: MIT
local starters = assert(SC_TEST_NATIVE_STARTERS, "the native work test loader must expose the starter seam")
local SC = LivingFellows
assert(not starters.startWeaponEquip and not SC.NativeActions, "reading a missing starter must leave the owner absent")
local actor, intent = {}, {}
local function admit(actualActor, actualIntent)
    assert(actualActor == actor and actualIntent == intent, "starter arguments must retain their identity")
    return true, nil, actualIntent
end
starters.startWeaponEquip = admit
local accepted, reason, result = SC.NativeActions.startWeaponEquip(actor, intent)
assert(accepted and reason == nil and result == intent, "a policy stub preserves the original return shape")

local earlier = SC.NativeActions
local later = function() return false, "native_queue_busy" end
local nextActions = { startWeaponEquip = later }
assert(starters.replace(nextActions) == nextActions, "replacement keeps the fixture module table")
assert(starters.startWeaponEquip == later and earlier.startWeaponEquip == admit,
    "a later fixture phase resolves the current owner instead of holding the old table")
starters.startWeaponEquip = nil
assert(SC.NativeActions.startWeaponEquip == nil and earlier.startWeaponEquip == admit,
    "clearing the seam removes only the current fixture’s starter")
starters.startForaging = later
assert(not SC.Forage, "a staged double does not create the feature module before load")
SC.Forage = { startForaging = admit }
starters.apply("Forage")
assert(SC.Forage.startForaging == later and starters.startForaging == later,
    "the staged native double applied to the actual owner after load")
SC_TEST_REPORT = "NATIVE_STARTER_TEST_SEAM_PASS arguments=true returns=true owner_replacement=true"
