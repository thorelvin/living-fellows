-- SPDX-License-Identifier: MIT
assert(SC_ADDON_HARNESS_WORLD_INITIALIZED, "start must follow global mod-data init")
if SC_ADDON_KIT_PHASE or SC_ADDON_HARNESS_ACTIVE then
    -- The stock-Kahlua kit has no rendered native actor provider. Exercise the
    -- real active runtime with the bridge's availability supplied by this host.
    LivingFellows.Actor.checkBridge = function() return true end
    -- What a story start reads when game.ready goes out (bench_checks.lua).
    LivingFellows.Lifecycle.on("game.ready", "addon-kit", function()
        SC_ADDON_KIT_STORY = { LivingFellows.Scenarios.current() }
        local bench = LFApiTestBench
        if bench and bench.lf and bench.lf.quests then
            SC_ADDON_KIT_QUEST = { bench.lf.quests.get("bench-entry") }
        end
    end)
    -- The kit runs no frames; a check can run the runtime's one-second task itself.
    local register = LivingFellows.Scheduler.register
    LivingFellows.Scheduler.register = function(name, interval, priority, callback, options)
        if name == "computer-services" then SC_ADDON_KIT_SERVICES = callback end
        if name == "api.events" then SC_ADDON_KIT_EVENTS = callback end
        return register(name, interval, priority, callback, options)
    end
end
triggerEvent("OnGameStart")
local runtime = LivingFellows.Runtime
assert(runtime.isTickAttached() and runtime.tasksRegistered() and LivingFellows.Persistence.restoreStatus() == true,
    "the real Runtime must own its scheduler and tick after restoring the load")
