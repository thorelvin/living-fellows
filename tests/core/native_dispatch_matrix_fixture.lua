-- SPDX-License-Identifier: MIT
-- Use stock queue records and real owner readers while controlling engine state.
SC_TEST_LOCAL_CAPTURES = {
    ["SCNativeActions.lua"] = "movementActions visualActionSpecs windowActions fenceActions ropeActions ladderActions activeVisual activeGroundActions leavingFurniture BedExit activeFurnitureActions activeNeeds activeWork activeFinal",
    ["SCNativeCombatActions.lua"] = "equip",
    ["SCNativeMedicalActions.lua"] = "firstAid",
    ["SCNativeHabitActions.lua"] = "smoke drink",
    ["SCNativeTraversalActions.lua"] = "pending",
    ["SCNativeFireActions.lua"] = "records",
    ["SCNativeFishingNets.lua"] = "records",
    ["SCNativeWorkout.lua"] = "sessions",
}
