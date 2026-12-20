-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local fixture = AddonTaskFixture
local scheduler, performance = SC.Scheduler, SC.Performance
local function hasTask(name)
    for _, task in ipairs(scheduler.getStats().tasks) do
        if task.name == name then return true end
    end
    return false
end

assert(fixture.handle.isActive() and SC.Runtime.isTickAttached(), "failed add-on bind must leave Runtime active")
assert(hasTask("addon.fixture.tasks.overrun") and not hasTask("addon.fixture.tasks.broken"),
    "one failed bind must not prevent another task from binding")
assert(table.concat(fixture.logs, "\n"):find("fixture bind exception", 1, true), "bind exception must be logged")
assert(table.concat(fixture.logs, "\n"):find("fixture host startup failure", 1, true), "host startup exception must be logged")

local registered, sealReason = fixture.handle.tasks.every({})
assert(registered == false and sealReason == "api_sealed", "late task registration must be refused")
assert(SC.Runtime.reset(), "first Runtime teardown must succeed")
assert(SC.Runtime.start(), "Runtime must start again")
assert(hasTask("addon.fixture.tasks.overrun"), "Runtime must rebind its add-on tasks after scheduler reset")

local wall, hours = 1000, 10
function getGameTime() return { getWorldAgeHours = function() return hours end } end
fixture.precise, fixture.trace = wall, {}
scheduler._setClock(function() return wall end)
performance._setClock(function() return fixture.precise end)
performance.startSystemMinuteRates()
for _, task in ipairs(scheduler.getStats().tasks) do
    if task.name ~= "addon.fixture.tasks.overrun" then scheduler.setEnabled(task.name, false) end
end
assert(scheduler.register("fixture.stock-normal", 700, 26, function()
    fixture.trace[#fixture.trace + 1] = "stock"
    fixture.precise = fixture.precise + 3
end, { lane = "normal" }))
local function tick(at)
    wall, fixture.precise = at, at
    scheduler.tick()
end

tick(1000)
tick(1700)
assert(table.concat(fixture.trace, ",") == "stock", "an overdue add-on must yield to ready stock work in its lane")
assert(scheduler.unregister("fixture.stock-normal"))
tick(1701)
tick(1702)
assert(fixture.calls == 2 and fixture.remaining == 3, "the callback must receive its budget and continue next frame")
local _, overrunLogs = table.concat(fixture.logs, "\n"):gsub("task overrun overran", "")
assert(overrunLogs == 1, "overruns must be logged once and leave the task active")
assert(hasTask("addon.fixture.tasks.overrun"), "an overrun must not unregister a task")

hours = hours + 2 / 60
local savedEvents, savedStore = SC.ApiHost.events, SC.ApiHost.save
SC.ApiHost.events = { dropped = function() return 7 end }
SC.ApiHost.save = { sections = function()
    return {
        { id = "fixture.tasks", version = "1.0.0", entries = 3 },
        { id = "removed.pack", version = "2.0.0", entries = 8 },
        { id = "quarantined.pack", version = "3.0.0", quarantined = true },
    }
end }
local report = SC.Support.summary()
SC.ApiHost.events, SC.ApiHost.save = savedEvents, savedStore
for _, line in ipairs({
    "Living Fellows API " .. SC.API.version,
    "API add-on fixture.tasks 1.0.0: bound",
    "API work fixture.tasks: 0 jobs, 0 activities, plan 0.000 ms/game minute",
    "API task addon.fixture.tasks.overrun: 4.000 ms/game minute",
    "API task addon.fixture.tasks.broken: 0.000 ms/game minute (bind failed)",
    "API events.dropped: 7",
    "API add-on removed.pack 2.0.0: kept data only",
    "API saved section removed.pack: 8 entries",
    "API saved section quarantined.pack: size unknown (quarantined)",
}) do
    assert(report:find(line, 1, true), "support report missing " .. line)
end

scheduler.setEnabled("addon.fixture.tasks.overrun", false)
scheduler.setEnabled("addon.fixture.fails.a", true)
for index = 1, 4 do tick(1700 + index * 1000) end
assert(fixture.failures == 4, "the fixture must stage exactly four prior failures")
wall = 6600
scheduler.setEnabled("addon.fixture.fails.z", true)
tick(6600)
tick(7600)
assert(fixture.failures == 5 and fixture.lateCalls == 0,
    "the fifth error must stop even callbacks already staged for that frame")
assert(not hasTask("addon.fixture.fails.a") and not hasTask("addon.fixture.fails.z"),
    "disabling the task surface must unregister its tasks")
report = SC.Support.summary()
assert(report:find("fixture.fails 1.0.0: bound, tasks disabled (callback_errors)", 1, true),
    "the support report must show the disabled surface and reason")
SC_ADDON_HARNESS_REPORT = "ADDON_TASKS_PASS restart=1 continued=1 overruns=2 refused_bind=1"
