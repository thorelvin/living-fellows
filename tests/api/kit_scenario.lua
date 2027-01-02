-- SPDX-License-Identifier: MIT
local SC, kit = LivingFellows, SC_ADDON_KIT
local Folk, Search = SC_ADDON_KIT_FOLK, SC_ADDON_KIT_SEARCH
local phase = SC_ADDON_KIT_PHASE
local worldKey = "LF_AddonsV1"
local seedWorld = SC_ADDON_KIT_WORLD or {}
local seed = seedWorld[worldKey]
local perimeterId, worker = "example.perimeter", "sc-kit-perimeter"
local perimeterKind, whittleKind = perimeterId .. ":perimeter_walk", perimeterId .. ":whittle"
local openJobKey = "SC_ADDON_KIT_PERIMETER_OPEN_JOB"
local savedOpenJob = seedWorld[openJobKey]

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
    local function checkDefinitions(record)
        local _, issues = SC.ApiHost.definitionSummary(record)
        local issue = issues[1]
        if issue then
            local prefix = #kit.refused > 0 and "add-on refused registration or callback: " or ""
            error(prefix .. "add-on definition " .. issue.state .. ": " .. record.id .. " " .. issue.text)
        end
    end
    for _, record in ipairs(SC.ApiHost.ordered()) do checkDefinitions(record) end
    for _, record in pairs(SC.ApiHost.refusedAddons) do checkDefinitions(record) end
    assert(#kit.refused == 0, "add-on refused registration or callback: " .. table.concat(kit.refused, "; "))
end

local function jobInWorld(world, id)
    local store = world[SC.Identity.worldSaveKey]
    local camp = store and store.document and store.document.baseLife
    local active = camp and camp.bases[camp.activeBaseId]
    assert(active, "perimeter camp missing from the world save")
    for _, job in ipairs(active.jobs) do
        if job.id == id then return job end
    end
end

local function appendStatus(status)
    if status then SC_ADDON_HARNESS_REPORT = SC_ADDON_HARNESS_REPORT .. "\n" .. status end
end

if phase == "removed" then
    local folkStatus, searchStatus = Folk.removed(seedWorld), Search.removed(seedWorld)
    if savedOpenJob then
        local saved = assert(jobInWorld(seedWorld, savedOpenJob), "removal test requires a saved open job")
        assert(saved.type == perimeterKind and saved.state == "pending", "wrong saved job used for removal")
        assert(not SC.CampJobs.isAddonKind(perimeterKind) and not SC.DowntimeActivities.forRequest(whittleKind),
            "removed add-on work definitions are still bound")
        assert(SC.BaseLife.active() and not SC.BaseLife.job(savedOpenJob), "cold restore retained the orphan job")
    end
    if seed and seed.quests then
        assert(not SC.Quests.hasVisible(), "removed owners still have visible Notebook entries")
    end
    assert(equal(seed, save()), "removing the add-on changed or lost its saved data")
    SC_ADDON_HARNESS_REPORT = "ADDON_KIT_REMOVAL_PASS"
    appendStatus(folkStatus)
    appendStatus(searchStatus)
    if savedOpenJob then
        assert(not jobInWorld(SC_TEST_GLOBAL_MOD_DATA, savedOpenJob), "save revived the settled orphan job")
        SC_ADDON_HARNESS_REPORT = SC_ADDON_HARNESS_REPORT .. "\nADDON_KIT_OPEN_JOB_REMOVAL_PASS"
    end
    return
end

-- Check restored Notebook entries before author callbacks can set them again.
if phase == "restored" and seed and seed.quests then
    for _, row in ipairs(seed.quests) do
        local record = kit.records[row.owner]
        if record then
            local expected = { name = row.name, state = row.state }
            for key, value in pairs(row.data) do expected[key] = value end
            local actual = record.handle.quests and record.handle.quests.get(row.name)
            assert(equal(actual, expected), "re-enabling lost Notebook entry " .. row.owner .. ":" .. row.name)
        end
    end
end

-- Give actual game.ready listeners a slice before checking runtime refusals.
if SC_ADDON_KIT_EVENTS then SC_ADDON_KIT_EVENTS(getTimestampMs(), 100) end
checkRefusals()
kit.collectFolk()
local registered, jobs, activities, searches = 0, 0, 0, 0
local searchItems = {}
local function checkLabel(kind, observed)
    assert(SC.AddonText.english(observed.label, 48), "invalid add-on label for " .. kind)
end

local perimeter = kit.records[perimeterId]
for id, record in pairs(kit.records) do
    registered = registered + 1
    assert(record.handle.isActive(), "add-on inactive after startup: " .. id)
    for topic in pairs(record.definitions) do
        assert(SC.Dialogue.has(topic), "missing defined voice topic: " .. topic)
    end
    for kind, observed in pairs(record.jobs) do
        checkLabel(kind, observed)
        assert(SC.CampJobs.isAddonKind(kind) and SC.CampJobs.label(kind) == SC.AddonText.resolve(observed.label, 48),
            "missing exact registered job: " .. kind)
        jobs = jobs + 1
    end
    for kind, observed in pairs(record.activities) do
        checkLabel(kind, observed)
        assert(SC.DowntimeActivities.forRequest(kind), "missing registered downtime: " .. kind)
        activities = activities + 1
    end
    for kind, observed in pairs(record.searches) do
        checkLabel(kind, observed)
        local category = SC.SupplyCategories.byId(kind)
        assert(category and category.added and equal(category.label, observed.label) and equal(category.items, observed.items),
            "missing exact registered Search category: " .. kind)
        searches = searches + 1
        for _, item in ipairs(observed.items) do
            if string.sub(item, 1, 4) ~= "tag:" then
                searchItems[#searchItems + 1] = table.concat({ "ADDON_SEARCH_ITEM", kind, item }, "\t")
            end
        end
    end
    if phase == "restored" and record.root then
        local entry = seed and seed.addons[id]
        local expected = {}
        for key, value in pairs(record.defaults) do expected[key] = value end
        for key, value in pairs(entry and entry.data or {}) do expected[key] = value end
        assert(equal(expected, record.root), "re-enabling lost save.data for " .. id)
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
    appendStatus(Folk.restored(seedWorld))
    appendStatus(Search.restored(seedWorld))
    appendStatus(SC_ADDON_KIT_DEFINITIONS14.collect())
    if perimeter then
        assert(savedOpenJob and not SC.BaseLife.job(savedOpenJob), "reinstall revived the removed job")
        assert(not jobInWorld(seedWorld, savedOpenJob), "removed save still contains the open job")
        local store = save()
        assert(equal(seed.addons[perimeterId], store.addons[perimeterId]),
            "reinstall did not restore the perimeter count")
        SC_ADDON_HARNESS_REPORT = SC_ADDON_HARNESS_REPORT .. "\nADDON_KIT_OPEN_JOB_REINSTALL_PASS"
    end
    return
end

local localized
if kit.records["fixture.kit-translation"] then
    local kind = "fixture.kit-translation:stationery"
    assert(SC.UIExpeditions.searchCategoryLabel(kind) == "Paper and pencils", "English label did not read the common catalog")
    SC_ADDON_KIT_TEST_LOCALE = "FR"
    assert(SC.UIExpeditions.searchCategoryLabel(kind) == "Papier et crayons", "Search label did not follow the locale")
    assert(SC.AddonText.resolve({ translate = "UI_LFKitFallback" }, 189, true) == "Take the footpath behind the shed.",
        "missing French line did not fall back to English")
    SC_ADDON_KIT_TEST_LOCALE = nil
    localized = "ADDON_KIT_TRANSLATIONS_PASS locale=FR common=EN fallback=EN"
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

local function exercisePerimeter()
    local life = SC.BaseLife
    local planner = assert(perimeter.jobs[perimeterKind], "example perimeter job must use its published kind")
    local activity = assert(perimeter.activities[whittleKind], "example downtime must use its published kind")
    local finished = assert(perimeter.events["job.finished"], "example must subscribe to the public job event")
    assert(planner.label == "Walk the perimeter" and activity.label == "Whittling", "approved labels changed")
    assert(life.create({ x = 100, y = 100, z = 0 }, "Kit camp"))
    assert(life.assign(worker, "generalist", true))

    -- Supply one resident fact to the real camp view without creating an actor
    -- the stock Lua host cannot persist. The job ledger still owns the lease.
    local previousLookup, previousTime = SC.Registry.byId, getGameTime
    local resident, hour = { id = worker, recruited = true }, 22
    SC.Registry.byId = function(id)
        if id == worker then return resident end
        return previousLookup(id)
    end
    getGameTime = function()
        local time = previousTime()
        local function hourOfDay() return hour end
        time.getHour, time.getTimeOfDay = hourOfDay, hourOfDay
        return time
    end
    assert(life.setPolicy("workOutsideAtNight", false))
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1001
    SC.Scheduler.tick()
    assert(#life.active().jobs == 0, "perimeter planner scheduled outdoor work during quiet hours")
    hour = 12

    local function nextJob(delay)
        SC_TEST_CLOCK = SC_TEST_CLOCK + delay
        SC.Scheduler.tick()
        local base = life.active()
        assert(#base.jobs == 1 and base.jobs[1].type == perimeterKind, "real planner did not enqueue the perimeter job")
        return base.jobs[1]
    end

    local started = nextJob(1001)
    local moves, poses, speech = 0, 0, 0
    local visited = {}
    for _, step in ipairs(started.target.steps) do
        if step[1] == "moveTo" then
            local point = tostring(step.x) .. ":" .. tostring(step.y) .. ":" .. tostring(step.z)
            assert(not visited[point] and life.withinWorkReach(step), "perimeter step must visit a distinct reachable point")
            visited[point], moves = true, moves + 1
        elseif step[1] == "pose" and step[2] == "look_around" then
            poses = poses + 1
        elseif step[1] == "say" then
            assert(perimeter.definitions[step[2]], "perimeter planner must use its registered voice topic")
            speech = speech + 1
        end
    end
    assert(moves == 3 and poses > 0 and speech > 0 and planner.calls > 0, "perimeter plan must walk, look and speak")
    local claimed, why = life.claimJob(worker)
    assert(claimed == started and why == "job_claimed", "camp did not lease the perimeter job")
    assert(life.completeJob(started.id, worker))
    assert(finished.calls == 0 and not life.job(started.id), "job.finished must follow committed settlement")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1
    SC.Scheduler.tick()
    local payload = finished.payload
    assert(finished.calls == 1 and payload and payload.companion == worker and payload.kind == perimeterKind
        and payload.job == started.id and payload.outcome == "completed", "actual perimeter completion did not reach the listener")

    local open = nextJob(planner.interval + 1001)
    assert(open.id ~= started.id and open.state == "pending", "removal test needs a second, open job")
    SC.Registry.byId, getGameTime = previousLookup, previousTime
    return open.id
end

local openJob = perimeter and exercisePerimeter()
local samples = {
    companion = "sc-kit-companion", folk = "builtin", at = SC_TEST_CLOCK, order = "stay", previous = "follow",
    serial = 1, reason = "dismissed", trip = "kit-trip", kind = "scout",
    members = { "sc-kit-companion" }, outcome = "completed", job = "job:1",
}
local lifecycleSamples = {
    ["spawn.finished"] = { request = 1, how = "appear", recruited = false,
        source = "example.kit", outcome = "spawned", id = "sc-kit-person" },
    ["person.left"] = { id = "sc-kit-person", source = "example.kit", reason = "addon_missing", at = SC_TEST_CLOCK },
    ["person.died"] = { id = "sc-kit-person", source = "example.kit", at = SC_TEST_CLOCK },
    ["health.changed"] = { id = "sc-kit-companion", health = "badly_hurt", previous = "hurt" },
    ["relationship.changed"] = { id = "sc-kit-companion", trust = 10, bond = 10, tier = "ally" },
    ["rescue.changed"] = { id = "sc-kit-companion", action = "carry", state = "declined" },
    ["inventory.transferred"] = { id = "sc-kit-companion", receipt = "kit", toPerson = {}, toPlayer = { "Base.Bandage" } },
    ["move.finished"] = { id = "sc-kit-companion", handle = "kit", outcome = "arrived" },
    ["move.reached"] = { id = "sc-kit-companion", handle = "kit", point = 1, round = 1 },
    ["place.entered"] = { handle = "kit", x = 100, y = 100, z = 0, who = "player" },
    ["place.left"] = { handle = "kit", x = 101, y = 100, z = 0, who = "player" },
    ["escort.finished"] = { id = "sc-kit-person", handle = "kit", outcome = "arrived" },
    ["standoff.finished"] = { handle = "kit", outcome = "paid", people = { "sc-kit-person" }, items = {} },
    ["scenario.started"] = { name = "kit", people = {} },
    ["quest.dropped"] = { name = "kit" },
    ["group.appeared"] = { name = "kit", kind = "household", standing = "wary" },
    ["group.met"] = { name = "kit", kind = "household", standing = "wary" },
    ["group.changed"] = { name = "kit", kind = "household", standing = "hostile", previous = "wary", cause = "theft" },
    ["group.gone"] = { name = "kit", kind = "household", outcome = "dispersed" },
    ["note.read"] = { name = "kit", gameHour = 36.5 },
    ["clear.finished"] = { handle = "kit", outcome = "cleared", removed = 0, left = 0 },
    ["dialogue.closed"] = { id = "sc-kit-companion", name = "kit", reason = "finished" },
}
local workKinds = {
    ["job.started"] = "sort", ["job.finished"] = "sort",
    ["activity.started"] = "resting", ["activity.finished"] = "resting",
}
local events, intervals = {}, 1
for _, record in pairs(kit.records) do
    for name, observation in pairs(record.events) do
        if observation.calls == 0 then events[name] = true end
    end
    for _, task in pairs(record.tasks) do intervals = math.max(intervals, task.interval) end
end

-- Timer delivery must consume an actual deadline. Let the scheduler expire
-- the first timer, supplying a short one only for an idle listener.
if events["timer.finished"] then
    events["timer.finished"] = nil
    local previous = getGameTime
    local hour = previous():getWorldAgeHours()
    for _, owner in ipairs(SC.ApiHost.ordered()) do
        local record = kit.records[owner.id]
        local listener = record.events["timer.finished"]
        if listener and listener.calls == 0 then
            if not owner.timerState.first then
                assert(record.handle.timers.start("kit_timer", 1 / 60))
            end
            hour = math.max(hour, owner.timerState.first.due)
        end
    end
    getGameTime = function()
        local clock = previous()
        clock.getWorldAgeHours = function() return hour end
        return clock
    end
end

local names = {}
for name in pairs(events) do names[#names + 1] = name end
table.sort(names)
for _, name in ipairs(names) do
    local contract = assert(SC.ApiDescriptor.events[name], "missing public event descriptor: " .. name)
    local payload, optional = {}, {}
    for _, key in ipairs(contract.optional or {}) do optional[key] = true end
    for key in pairs(contract.fields) do
        local example = lifecycleSamples[name]
        local value = example and example[key]
        if not example then value = key == "kind" and workKinds[name] or samples[key] end
        if value ~= nil or not optional[key] then
            assert(value ~= nil, "missing kit sample for " .. name .. "." .. key)
            payload[key] = value
        end
    end
    if contract.audience == "owner" then
        for id, record in pairs(kit.records) do
            if record.events[name] and record.events[name].calls == 0 then
                SC.Lifecycle.notify(name, payload, { owner = id })
            end
        end
    else
        SC.Lifecycle.notify(name, payload)
    end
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

local folkStatus, searchStatus = Folk.installed(kit.records), Search.installed(kit.records)
local lynn, repair = kit.records["example.lynn-repair"], kit.records["example.repair-search"]
if lynn or repair then
    for _ = 1, 32 do
        SC_TEST_CLOCK = SC_TEST_CLOCK + 1
        SC.Scheduler.tick()
    end
end
if lynn then
    local met, recruited = lynn.events["folk.met"], lynn.events["folk.recruited"]
    assert(met.payload.folk == "example.lynn-repair:lynn" and recruited.payload.folk == met.payload.folk
        and string.find(recruited.payload.companion, "^sc%-kit%-folk%-"),
        "Lynn's example did not receive the real Folk lifecycle events")
end
if repair then
    local departed, returned = repair.events["trip.departed"], repair.events["trip.returned"]
    assert(departed.payload.category == "example.repair-search:repair_supplies"
        and returned.payload.category == departed.payload.category and returned.payload.outcome == "returned",
        "repair supplies did not receive the real Search lifecycle events")
end
local definitions14 = SC_ADDON_KIT_DEFINITIONS14.collect()
local store = save()
for id, record in pairs(kit.records) do
    if record.root and not equal(record.root, {}) then
        assert(store and store.addons[id] and equal(store.addons[id].data, record.root),
            "add-on save.data did not commit: " .. id)
    end
    if record.saved then
        assert(store and store.addons[id] and record.saved.calls == 1,
            "add-on save section did not commit: " .. id)
    end
end
checkRefusals()

SC_ADDON_HARNESS_REPORT = SCVoiceTextDump.report(kit.rows)
    .. "\nADDON_KIT_SCENARIO_PASS events=" .. eventCount .. " tasks=" .. taskCount
appendStatus(localized)
appendStatus(definitions14)
appendStatus(folkStatus)
appendStatus(searchStatus)
appendStatus(SC_ADDON_KIT_DEFINITIONS14.untested())
local folkAssets = kit.folkAssets()
if #folkAssets > 0 then appendStatus(table.concat(folkAssets, "\n")) end
if jobs > 0 or activities > 0 then
    SC_ADDON_HARNESS_REPORT = SC_ADDON_HARNESS_REPORT .. "\nADDON_KIT_LABELS_PASS jobs=" .. jobs
        .. " activities=" .. activities
end
if searches > 0 then
    SC_ADDON_HARNESS_REPORT = SC_ADDON_HARNESS_REPORT .. "\nADDON_KIT_SEARCH_PASS categories=" .. searches
    if #searchItems > 0 then
        table.sort(searchItems)
        SC_ADDON_HARNESS_REPORT = SC_ADDON_HARNESS_REPORT .. "\n" .. table.concat(searchItems, "\n")
    end
end
if openJob then
    local saved = assert(jobInWorld(SC_TEST_GLOBAL_MOD_DATA, openJob), "actual save omitted the open perimeter job")
    assert(saved.type == perimeterKind and saved.state == "pending", "actual save changed the open perimeter lease")
    local entry = assert(store and store.addons[perimeterId], "perimeter save section was missing")
    assert(equal(entry.data, { rounds = { [worker] = 1 } }), "completion must count just one walk for its companion")
    SC_TEST_GLOBAL_MOD_DATA[openJobKey] = openJob
    SC_ADDON_HARNESS_REPORT = SC_ADDON_HARNESS_REPORT .. "\nADDON_KIT_PERIMETER_PASS rounds=1 open_job=1"
end
