-- SPDX-License-Identifier: MIT
local SC = LivingFellows
assert(SC and SC.Bootstrap and SC.Bootstrap.isInstalled(),
    "Living Fellows must register its real load callbacks before world init")
triggerEvent("OnInitGlobalModData", SC_ADDON_KIT_WORLD == nil)
assert(ModData.get(SC.Identity.worldSaveKey), "the actual init hook must bind the LF world store")
SC_ADDON_HARNESS_WORLD_INITIALIZED = true
