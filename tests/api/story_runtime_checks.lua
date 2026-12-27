-- SPDX-License-Identifier: MIT
-- A world boot verifies the actual Runtime registration, wake and teardown.
local SC, F = LivingFellows, LFDefinitionStatusFixture
local lf, scheduler = F.main, SC.Scheduler
local function readTask()
    for _, task in ipairs(scheduler.getStats().tasks) do
        if task.name == "addon-scenes" then return task end
    end
end
local task = assert(readTask(), "Runtime registers the scene task")
assert(task.lane == "background" and task.interval == 250 and task.fixedInterval and not task.enabled,
    "scene task is fixed at 250 ms and sleeps when idle")
for _, row in ipairs(scheduler.getStats().tasks) do
    if row.name ~= task.name then scheduler.setEnabled(row.name, false) end
end

local id, actor = "sc-runtime-story", {}
function actor:getX() return 10 end
function actor:getY() return 10 end
function actor:getZ() return 0 end
function actor:getSquare() return {} end
function actor:getCurrentSquare() return self:getSquare() end
function actor:isDead() return false end
local record = { id = id, actor = actor, recruited = true, runtime = {} }
local byId, isActive = SC.Registry.byId, SC.Registry.isActive
local getPlayer, timestamp = getSpecificPlayer, SC.GameplayUtil.nowMs
local now = 100000
SC.Registry.byId = function(value) if value == id then return record end return byId(value) end
SC.Registry.isActive = function(body, value) return body == actor and value == id or isActive(body, value) end
getSpecificPlayer = function(slot) if slot == 0 then return actor end end
SC.GameplayUtil.nowMs = function() return now end
scheduler._setClock(function() return now end)
local callbacks = 0
local scene = { people = { friend = id }, beats = { { wait = 0.5 } } }
local handle = assert(lf.people.playScene(scene, function() callbacks = callbacks + 1 end))
assert(readTask().enabled and select(3, lf.people.sceneStatus(handle)) == 0, "playScene wakes the real task")
scheduler.tick()
-- Nothing moves this person's decisions, so the scene waits out its four seconds.
assert(select(3, lf.people.sceneStatus(handle)) == 0, "the scheduled pulse waits until everyone has stopped")
now = now + 4000
scheduler.tick()
assert(select(3, lf.people.sceneStatus(handle)) == 1, "the scheduled pulse plays the first beat")
now = now + 3000
scheduler.tick()
assert(callbacks == 1 and not readTask().enabled, "the scheduled task sleeps after the last scene")
local second = assert(lf.people.playScene(scene, function() callbacks = callbacks + 1 end))
SC.Registry.byId, SC.Registry.isActive = byId, isActive
getSpecificPlayer, SC.GameplayUtil.nowMs = getPlayer, timestamp
scheduler._setClock(nil)
assert(SC.Runtime.onMainMenuEnter())
assert(not SC.AddonScenes.isRunning() and not SC.AddonScenes.status("fixture.b-definitions", second)
    and callbacks == 1, "world exit clears scenes without a callback")
SC_ADDON_HARNESS_REPORT = "API_STORY_RUNTIME_PASS"
