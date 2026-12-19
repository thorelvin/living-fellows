-- SPDX-License-Identifier: MIT
local SC, observed = LivingFellows, AddonEventRuntimeFixture
local scheduler = SC.Scheduler
local function eventTaskPresent()
    for _, task in ipairs(scheduler.getStats().tasks) do
        if task.name == "api.events" then return true end
    end
    return false
end

assert(not observed.handle.isActive(), "the headless startup has no native actor bridge")
assert(not eventTaskPresent(), "inactive startup must not schedule public event delivery")

assert(SC.Runtime.reset())
SC.Actor.checkBridge = function() return true end
assert(SC.Runtime.start() and observed.handle.isActive(), "the active Runtime admits event delivery")
assert(eventTaskPresent())
for _, task in ipairs(scheduler.getStats().tasks) do
    if task.name ~= "api.events" then scheduler.setEnabled(task.name, false) end
end

local wall, precise, stockRuns = 1000, 1000, 0
scheduler._setClock(function() return wall end)
SC.Performance._setClock(function() return precise end)
assert(scheduler.register("fixture.stock-background", 1000, 6, function()
    stockRuns = stockRuns + 1
    precise = precise + SC.Config.get("frameBudgetMs")
end, { lane = "background" }))

local function tick(at)
    wall, precise = at, at
    scheduler.tick()
end

local function order(serial)
    SC.Lifecycle.notify("order.changed", { companion = "sc-event-fixture", order = "stay", serial = serial })
end

order(1)
tick(1000)
tick(2000)
assert(stockRuns == 1 and observed.ready == 0 and observed.orders == 0,
    "ready Living Fellows background work must be admitted before an overdue add-on event")

assert(scheduler.unregister("fixture.stock-background"))
tick(2001)
assert(observed.ready == 1 and observed.orders == 1,
    "active startup emits one ready event and resumes queued work after stock")

order(2)
SC.State.active = false
tick(2002)
assert(observed.orders == 1, "event delivery must skip an add-on whose Runtime has become inactive")
SC.State.active = true
order(3)
tick(2003)
assert(observed.orders == 2, "a later active event still delivers once")

SC_ADDON_HARNESS_REPORT = "API_EVENT_RUNTIME_PASS inactive_bind=false ready=1 stock_first=true inactive_callback=false"
