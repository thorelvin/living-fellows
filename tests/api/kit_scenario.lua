-- SPDX-License-Identifier: MIT
local SC, kit = LivingFellows, SC_ADDON_KIT
local phase = SC_ADDON_KIT_PHASE
local worldKey = "LF_AddonsV1"
local seed = SC_ADDON_KIT_WORLD and SC_ADDON_KIT_WORLD[worldKey]

local function equal(left, right)
    if type(left) ~= type(right) then return false end
    if type(left) ~= "table" then return left == right end
    for key, value in pairs(left) do
        if not equal(value, right[key]) then return false end
    end
    for key in pairs(right) do
        if left[key] == nil then return false end
    end
    return true
end

local function save()
    local saved, reason = SC.Runtime.save()
    assert(saved == true, "Living Fellows save failed: " .. tostring(reason))
    return ModData.get(worldKey)
end

local function checkRefusals()
    assert(#kit.refused == 0, "add-on refused registration or callback: " .. table.concat(kit.refused, "; "))
end

if phase == "removed" then
    assert(equal(seed, save()), "removing the add-on changed or lost its saved data")
    SC_ADDON_HARNESS_REPORT = "ADDON_KIT_REMOVAL_PASS"
    return
end

checkRefusals()
local registered = 0
for id, record in pairs(kit.records) do
    registered = registered + 1
    assert(record.handle.isActive(), "add-on inactive after startup: " .. id)
    for topic in pairs(record.definitions) do
        assert(SC.Dialogue.has(topic), "missing defined voice topic: " .. topic)
    end
    if phase == "restored" and record.restored then
        local entry = seed and seed.addons[id]
        assert(entry and record.restored.calls == 1 and equal(entry.data, record.restored.data),
            "re-enabling the add-on did not restore its saved data: " .. id)
    end
end
assert(registered > 0, "the add-on did not register through API.addon during file load")

if phase == "restored" then
    SC_ADDON_HARNESS_REPORT = "ADDON_KIT_RESTORE_PASS"
    return
end

-- Use deterministic time and the real scheduler. The sample companion ID is
-- passed like any other public payload; its native actor is outside this test.
local function timeNow() return SC_TEST_CLOCK end
SC.Scheduler._setClock(timeNow)
SC.Performance._setClock(timeNow)
SC_TEST_CLOCK = 100000
SC.Scheduler.tick()
SC_TEST_CLOCK = SC_TEST_CLOCK + 1
SC.Scheduler.tick()

local samples = {
    companion = "sc-kit-companion", at = SC_TEST_CLOCK, order = "stay", previous = "follow",
    serial = 1, reason = "dismissed", trip = "kit-trip", kind = "scout",
    members = { "sc-kit-companion" }, outcome = "completed",
}
local events, intervals = {}, 1
for _, record in pairs(kit.records) do
    for name, observation in pairs(record.events) do
        if observation.calls == 0 then events[name] = true end
    end
    for _, task in pairs(record.tasks) do intervals = math.max(intervals, task.interval) end
end

local names = {}
for name in pairs(events) do names[#names + 1] = name end
table.sort(names)
for _, name in ipairs(names) do
    local contract = assert(SC.ApiDescriptor.events[name], "missing public event descriptor: " .. name)
    local payload = {}
    for key in pairs(contract.fields) do
        payload[key] = assert(samples[key], "missing kit sample for " .. name .. "." .. key)
    end
    SC.Lifecycle.notify(name, payload)
end
for _ = 1, 32 do
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1
    SC.Scheduler.tick()
end
SC_TEST_CLOCK = SC_TEST_CLOCK + intervals
SC.Scheduler.tick()

local eventCount, taskCount = 0, 0
for _, record in pairs(kit.records) do
    for _, observed in pairs(record.events) do
        assert(observed.calls > 0, "event did not reach its add-on callback: " .. observed.name)
        eventCount = eventCount + 1
    end
    for _, observed in pairs(record.tasks) do
        assert(observed.calls > 0, "scheduled task did not run: " .. observed.name)
        taskCount = taskCount + 1
    end
end
checkRefusals()

local store = save()
for id, record in pairs(kit.records) do
    if record.saved then
        assert(store and store.addons[id] and record.saved.calls == 1,
            "add-on save section did not commit: " .. id)
    end
end
checkRefusals()

SC_ADDON_HARNESS_REPORT = SCVoiceTextDump.report(kit.rows)
    .. "\nADDON_KIT_SCENARIO_PASS events=" .. eventCount .. " tasks=" .. taskCount
