-- SPDX-License-Identifier: MIT
assert(SC_ADDON_HARNESS_WORLD_INITIALIZED, "start must follow global mod-data init")
if SC_ADDON_KIT_PHASE then
    -- The stock-Kahlua kit has no rendered native actor provider. Exercise the
    -- real active runtime with the bridge's availability supplied by this host.
    LivingFellows.Actor.checkBridge = function() return true end
end
triggerEvent("OnGameStart")
local runtime = LivingFellows.Runtime
assert(runtime.isTickAttached() and runtime.tasksRegistered() and LivingFellows.Persistence.restoreStatus() == true,
    "the real Runtime must own its scheduler and tick after restoring the load")
