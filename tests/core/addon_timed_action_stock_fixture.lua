-- SPDX-License-Identifier: MIT
-- Outside-engine globals required to load the unmodified stock queue and action.
local function state()
    local instance = {}
    return { instance = function() return instance end }
end
ClimbThroughWindowState, ClimbOverFenceState = state(), state()
ClimbOverWallState, ClimbState, ClimbDownState = state(), state(), state()
CloseWindowState, OpenWindowState, ForceOpenState = state(), state(), state()
Events = { OnTick = { Add = function() end } }
ISLogSystem = { logAction = function() end }
function table.wipe(values)
    for key in pairs(values) do values[key] = nil end
end