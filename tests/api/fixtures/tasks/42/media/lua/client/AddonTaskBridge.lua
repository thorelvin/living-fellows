-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local fixture = AddonTaskFixture
-- Allow the real Runtime to become active without a rendered actor provider.
SC.Actor.checkBridge = function() return true end
local output = print
function print(line, ...)
    if type(line) == "string" then fixture.logs[#fixture.logs + 1] = line end
    if type(output) == "function" then output(line, ...) end
end

local register = SC.Scheduler.register
function SC.Scheduler.register(name, ...)
    if name == "addon.fixture.tasks.broken" then error("fixture bind exception") end
    return register(name, ...)
end


local startTasks = SC.ApiHost.tasks.startRuntime
function SC.ApiHost.tasks.startRuntime(...)
    startTasks(...)
    error("fixture host startup failure")
end
