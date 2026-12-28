-- SPDX-License-Identifier: MIT
-- The recovery harness already sealed its owner and started the runtime.
-- Bind only the save fields needed by the two remaining cases.
local SC = LivingFellows
local save = SC.ApiHost.save
SC.PreparedPlaces.bindHost(save.field("preparedPlaces", SC.PreparedPlaces.limits), SC.ApiHost.placeOwnerPresent)
SC.AddonGroups.bindManualHost(save.field("manualGroups", SC.AddonGroups.manualLimits))
SC.PreparedPlaces.start()
SC.AddonGroups.startManual()
LFTestRecoveryPlaces(LFPlaceTest)
