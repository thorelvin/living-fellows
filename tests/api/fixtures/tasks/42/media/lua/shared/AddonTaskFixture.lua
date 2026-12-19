-- SPDX-License-Identifier: MIT

local api = assert(require "LivingFellowsAPI")
local fixture = { logs = {}, calls = 0, failures = 0, lateCalls = 0 }
AddonTaskFixture = fixture
local lf = assert(api.addon { id = "fixture.tasks", name = "Task Fixture", version = "1.0.0", api = "1.0" })
fixture.handle = lf
local hooks = assert(lf.tasks)

local function refuse(definition, expected)
    local accepted, reason = hooks.every(definition)
    assert(accepted == false and reason == expected, expected .. " must refuse")
end

refuse(nil, "task_definition_invalid")
refuse(setmetatable({}, {}), "task_definition_invalid")
refuse({ name = "another.name" }, "task_name_invalid")
refuse({ name = "interval", lane = "normal", intervalMs = 249, run = function() end }, "task_interval_invalid")
refuse({ name = "interval", lane = "normal", intervalMs = math.huge, run = function() end }, "task_interval_invalid")
refuse({ name = "lane", lane = "critical", intervalMs = 250, run = function() end }, "task_lane_invalid")
refuse({ name = "lane", lane = "high", intervalMs = 250, run = function() end }, "task_lane_invalid")
refuse({ name = "run", lane = "normal", intervalMs = 250, run = true }, "task_callback_invalid")

local run = { name = "overrun", intervalMs = 250, lane = "normal", run = function(remaining)
    fixture.calls = fixture.calls + 1
    fixture.remaining = remaining
    fixture.trace[#fixture.trace + 1] = "addon"
    fixture.precise = fixture.precise + 4
    if fixture.calls == 1 then return "pending" end
end }
assert(hooks.every(run))
refuse(run, "task_name_taken")
run.run = function() error("registration must copy the supplied fields") end
run.lane = "critical"
assert(hooks.every { name = "broken", intervalMs = 250, lane = "background", run = function()
    error("a rejected bind must never run")
end })

local failing = assert(api.addon { id = "fixture.fails", name = "Task Failures", version = "1.0.0", api = "1.0" })
assert(failing.tasks.every { name = "a", intervalMs = 250, lane = "background", run = function()
    fixture.failures = fixture.failures + 1
    error("fixture callback failure")
end })
assert(failing.tasks.every { name = "z", intervalMs = 250, lane = "background", run = function()
    fixture.lateCalls = fixture.lateCalls + 1
end })
