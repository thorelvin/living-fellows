-- SPDX-License-Identifier: MIT
assert(SC_ADDON_HARNESS_WORLD_INITIALIZED, "start must follow global mod-data init")
triggerEvent("OnGameStart")
local runtime = LivingFellows.Runtime
assert(runtime.isTickAttached() and runtime.tasksRegistered() and LivingFellows.Persistence.restoreStatus() == true,
    "the real Runtime must own its scheduler and tick after restoring the load")
