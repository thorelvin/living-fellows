-- SPDX-License-Identifier: MIT
-- Native class presence matters: PZOptimizer can be installed without an enabled Lua mod.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.PZOptimizerAdapter = SC.PZOptimizerAdapter or {}
local Adapter = SC.PZOptimizerAdapter
local state, reason = "absent", "PZOptimizer has not been checked"

function Adapter.initialize()
    local bridge = SCBridge
    local okay, nextState, nextReason
    if bridge and type(bridge.getPZOptimizerAdapterState) == "function"
        and type(bridge.getPZOptimizerAdapterReason) == "function" then
        okay, nextState = pcall(bridge.getPZOptimizerAdapterState)
        if okay then okay, nextReason = pcall(bridge.getPZOptimizerAdapterReason) end
    end
    if not okay then
        nextState, nextReason = "unavailable", "Native PZOptimizer detection is unavailable"
    end
    if state ~= nextState or reason ~= nextReason then
        state, reason = nextState, nextReason
        if state == "unsupported" and SC.Diagnostics then
            SC.Diagnostics.report("pzoptimizer-adapter", nil, "PZOptimizer adapter unavailable", reason)
        end
        print("[LivingFellows] PZOptimizer: " .. tostring(state) .. " - " .. tostring(reason))
    end
end

function Adapter.status()
    return { state = state, reason = reason }
end

function Adapter.reset()
    state, reason = "absent", "PZOptimizer has not been checked"
    return true
end

return Adapter
