-- SPDX-License-Identifier: MIT
local fixture = SC_TEST_RETRY_FIXTURE()
local Life = fixture.life
local Jobs = LivingFellows.CampJobs
local rows = {}
local history = { { "first", 0 }, { "sixth", 5 }, { "seventh", 6 } }

local function encode(value)
    if value == nil then return "-" end
    if type(value) == "table" then return value.state or "-" end
    return tostring(value)
end

local function serialize(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = encode(select(i, ...)) end
    return table.concat(parts, " | ")
end

local function observe(kind, reason, label, attempts, options)
    local job = fixture.prepare(kind, reason, attempts, options)
    local key = serialize(kind, options and options.reasonLabel or reason, label)
    assert(fixture.block(), "BaseWork did not block " .. key .. " (" .. encode(job.state) .. ")")

    local now, at = fixture.clock, job.retryAt
    local parked, auto = Life.jobParked(job), Life.jobAutoRetry(job)
    assert(not parked and auto, "blocked jobs always retain timed eligibility: " .. key)
    local summary = fixture.summary()
    local before, due = fixture.claimAt(at - 1), fixture.claimAt(at)
    local priorityBefore, priorityDue = fixture.priorityAt(at - 1), fixture.priorityAt(at)
    SC_TEST_CLOCK = now
    local count, delay, blocker, scans = job.attempts, at - now, job.blocker, job.haulScanChanges
    local capture = options and options.captureAnimalReason and encode(fixture.animalReason) or nil
    local retried, result = Life.retryJob(job.id)
    rows[#rows + 1] = key .. " -> " .. serialize(count, delay, parked, auto, before, due,
        summary.parked, summary.autoRetry, summary.retryRemainingMs, retried, result,
        priorityBefore, priorityDue, scans, blocker, capture)
end

local reasons, types = {}, {}
for reason in string.gmatch(assert(SC_TEST_RETRY_REASONS), "[^\r\n]+") do
    reasons[#reasons + 1] = reason
end
for kind in pairs(Jobs.types) do
    if Jobs.canonicalType(kind) == kind then types[#types + 1] = kind end
end
assert(#reasons > 0 and #types > 0)
table.sort(types)
local dynamic = "path_blocked:blocked_dynamic"
for _, kind in ipairs(types) do
    local job = fixture.prepare(kind, dynamic, 5)
    assert(fixture.block(), "dynamic block dispatch for " .. kind)
    local delay = job.retryAt - fixture.clock
    assert(delay == 2000 and job.attempts == 5,
        "dynamic block must wait 2 s and preserve prior failures for " .. kind
            .. ": delay=" .. delay .. ", attempts=" .. job.attempts)
    assert(not Life.jobRetryDue(job, job.retryAt - 1) and Life.jobRetryDue(job, job.retryAt),
        "dynamic block must become due after its fixed pause for " .. kind)
end

local crowdJob = fixture.prepare("sort", dynamic, 0)
crowdJob.id = "job:retry"
for hit = 1, 5 do
    assert(fixture.block())
    local delay = hit <= 3 and 2000 or (hit - 3) * 60000
    assert(crowdJob.attempts == math.max(0, hit - 3) and crowdJob.retryAt - fixture.clock == delay,
        "persistent crowd must enter the regular cadence after three quick retries")
    assert(not fixture.claimAt(crowdJob.retryAt - 1) and fixture.claimAt(crowdJob.retryAt),
        "sort must offer the same job again when its crowd pause expires")
    fixture.clock = crowdJob.retryAt
    assert(fixture.reclaim(fixture.clock) == crowdJob, "worker must reclaim the same sort job")
end
assert(Life.noteJobStorageProgress(crowdJob.id, fixture.worker))
assert(fixture.block() and crowdJob.retryAt - fixture.clock == 2000,
    "verified storage progress must restore the short crowd pause")
for _ = 1, 3 do
    fixture.clock = crowdJob.retryAt
    assert(fixture.reclaim(fixture.clock) == crowdJob)
    assert(fixture.block())
end
local savedCrowd = assert(Life.export())
assert(Life.restore(savedCrowd))
local restoredCrowd = assert(Life.job(crowdJob.id))
assert(not Life.jobRetryDue(restoredCrowd, restoredCrowd.retryAt - 1)
    and Life.jobRetryDue(restoredCrowd, restoredCrowd.retryAt)
    and restoredCrowd.dynamicBlocks == crowdJob.dynamicBlocks, "load must keep the crowd pause and budget")
assert(Life.retryJob(restoredCrowd.id) and restoredCrowd.dynamicBlocks == nil,
    "manual Retry must reset the crowd budget")
fixture.resetDocument()

for _, reason in ipairs({ "path_blocked:blocked_static", "path_blocked:door_locked", "no_path" }) do
    for attempts = 0, 2 do
        local job = fixture.prepare("sort", reason, attempts)
        assert(fixture.block() and job.attempts == attempts + 1
            and job.retryAt - fixture.clock == 60000 * (attempts + 1), "ordinary backoff for " .. reason)
    end
end

for _, reason in ipairs({ "missing_build_supply:Base.Hammer", "dressing_storage_missing",
    "animal_device_unavailable", "animal_milk_food_storage_missing", "animal_manure_capacity",
    "chef_craft_surface_missing", "chef_tool_missing:Base.KitchenKnife", "trap_craft_place_unavailable",
    "chef_propane_needed", "chef_cook_site_unavailable", "chef_cook_ground_occupied",
    "chef_cook_spot_has_other_fire", "trapper_site_obstructed",
    "grave-site_area_empty", "no_grave_site_near_body", "wash_sink_carry_capacity_low",
    "lumber_night", "raining", "animal_milk_stressed", "worker_exhausted", "work_side_busy" }) do
    local job = fixture.prepare("sort", reason, 8)
    assert(fixture.block() and job.attempts == 8 and job.retryAt - fixture.clock == 60000,
        "waiting must take one minute and preserve eight failures: " .. reason)
end

local oldWait = fixture.prepare("sort", "destination_full", 8)
oldWait.id = "job:retry"
assert(fixture.block())
oldWait.retryAt = fixture.clock + 600000
assert(Life.restore(assert(Life.export())))
local reloadedWait = assert(Life.job(oldWait.id))
assert(reloadedWait.attempts == 8 and reloadedWait.retryAt == fixture.clock + 60000,
    "restore must shorten the prior build's long waiting deadline without erasing failures")
fixture.resetDocument()

for _, kind in ipairs(types) do
    for _, reason in ipairs(reasons) do
        for _, attempt in ipairs(history) do observe(kind, reason, attempt[1], attempt[2]) end
    end
end

-- R3. Exercise the optional terminal classifier with the owner's terminal
-- flag unset, separately from the retry matrix's explicit terminal result.
for _, kind in ipairs({ "camp_craft", "trap", "trap_supply" }) do
    for _, reason in ipairs(reasons) do
        local job = fixture.prepare(kind, reason, 0, { terminal = false })
        local blocked = fixture.block()
        assert(blocked or job.state == "reserved", "unhandled field work lost its reservation")
        rows[#rows + 1] = serialize(kind, reason, "field-unhandled") .. " -> " .. serialize(blocked)
    end
end

-- These strings are delegated from NativeActions.finishWork rather than
-- spelled out as false returns in the field owner itself.
for _, kind in ipairs({ "camp_craft", "trap_supply" }) do
    for _, reason in ipairs({
        "work_action_still_active",
        "actor inventory is unavailable",
        "previous hand equipment could not be restored",
    }) do
        fixture.prepare(kind, reason, 0, { terminal = false })
        local blocked = fixture.block()
        rows[#rows + 1] = serialize(kind, reason, "native-finish-unhandled") .. " -> " .. serialize(blocked)
    end
end

local function special(kind, reason, label, options, attempts)
    observe(kind, reason, label, attempts or 5, options)
end

for count = 1, 3 do
    special("sort", "haul_scan_changed", "scan-" .. count, { haulScans = count - 1 }, count - 1)
end
special("barricade", "path_blocked:marker_probe", "marker-deny-before-route", {})
special("radio_work", "radio_work_unavailable", "owner-present", {}, 0)
special("radio_work", "radio_work_unavailable", "owner-absent", { radioAbsent = true }, 0)
special("preserve", "preserve_receipt_unverified", "review", { target = { phase = "review" } }, 0)
special("preserve", "preserve_receipt_unverified", "loading", { target = { phase = "load" } })
special("wash_dressings", "dressing_transfer_unverified", "review", {
    target = { dressingReview = true, dressingBatch = { owner = fixture.worker } },
}, 0)
special("sort", "haul_cargo_owner_unknown", "batch-waiting", { target = { retryTestBatchWaiting = true } }, 0)
special("gather_materials", "car_item_unverified", "order-owned", {})
special("production", "car_item_unverified", "order-owned", {})
special("barricade", "barricade_target_gone", "permanent-object-loss", {}, 0)
special("barricade", "no_path", "navigation-rearmed", { navigation = { rearmed = true } }, 0)
for _, setup in ipairs({
    { label = "preparation-empty" },
    { label = "preparation-selecting", stage = "selecting" },
    { label = "preparation-carrying", stage = "carrying" },
    { label = "preparation-seeking-water", stage = "seeking_water" },
    { label = "preparation-filling-water", stage = "filling_water" },
    { label = "preparation-active", stage = "working" },
    { label = "preparation-returning", stage = "returning" },
    { label = "preparation-has-item", stage = "selecting", itemId = 1 },
    { label = "preparation-has-source", stage = "selecting", sourceStorageId = "tools" },
    { label = "preparation-has-checkpoint", stage = "selecting", before = 1 },
    { label = "preparation-has-water-checkpoint", stage = "selecting", waterBefore = 1 },
    { label = "preparation-has-action", stage = "selecting", actionStartedAt = fixture.clock + 1 },
}) do
    special("vehicle_upkeep", "base_tire_pump_missing", setup.label, { target = setup })
end
for _, animal in ipairs({
    { "animal_manure_collect", "farm_supply_missing" },
    { "animal_shear", "animal_wool_storage_missing" },
    { "animal_shear", "animal_shear_tool_unavailable" },
    { "animal_shear", "farm_supply_missing" },
    { "animal_milk", "animal_milk_food_storage_missing" },
    { "animal_milk", "animal_milk_container_unavailable" },
    { "animal_milk", "farm_food_storage_missing" },
}) do
    special("farm", animal[2], animal[1], { target = { animal = true, operation = animal[1] } })
end
for _, untilMs in ipairs({ fixture.clock + 100000, fixture.clock + 100 }) do
    special("farm", "animal_action_incomplete", "device-cooldown-" .. untilMs, {
        target = { animal = true, operation = "animal_water", nativeZoneId = "retry", deviceKey = "drink" },
        cooldown = { reason = "animal_action_incomplete", untilMs = untilMs },
    })
end

special("barricade", "farm_supply_missing", "legacy-animal-retry-hook", {
    target = { animal = true, operation = "animal_manure_collect" }, captureAnimalReason = true,
}, 0)

special("farm", nil, "nil-reason", { reasonLabel = "<nil>", captureAnimalReason = true })
local long = string.rep("x", 193) .. "missing"
assert(#long == 200)
special("refuel_vehicle", long, "long-reason", { reasonLabel = "<200-character:missing>" })

fixture.resetDocument()
local unstarted = fixture.prepare("camp_craft", "missing_tool:Base.Hammer", 0, { target = { started = false } })
assert(fixture.block() and Life.job(unstarted.id) == unstarted and Life.jobAutoRetry(unstarted),
    "a failed craft that has yet to start stays in the queue")

-- The same failed job retries through the cap, gives up its lease each time,
-- and starts at one minute after verified progress.
fixture.resetDocument()
local repeated = fixture.prepare("sort", "no_path", 0)
for failure = 1, 15 do
    assert(fixture.block() and Life.jobFor(fixture.worker) == nil, "failure releases the lease")
    assert(repeated.retryAt - fixture.clock == math.min(failure, 10) * 60000,
        "linear retry interval " .. failure)
    assert(not Life.jobParked(repeated), "the cap must never park a job")
    assert(not fixture.claimAt(repeated.retryAt - 1), "retry cannot start early")
    fixture.clock = repeated.retryAt
    assert(fixture.reclaim(fixture.clock) == repeated, "retry remains claimable " .. failure)
end
assert(Life.noteJobStorageProgress(repeated.id, fixture.worker))
assert(fixture.block() and repeated.retryAt - fixture.clock == 60000, "progress resets the interval")

for _, scenario in ipairs({
    { kind = "barricade", reason = "no_path", wakes = true },
    { kind = "radio_work", reason = "radio_work_unavailable", options = { radioAbsent = true } },
    { kind = "preserve", reason = "preserve_receipt_unverified", options = { target = { phase = "review" } } },
    { kind = "camp_craft", reason = "path_blocked:marker_probe" },
    { kind = "forage", reason = "path_blocked:marker_probe" },
    { kind = "trap_supply", reason = "path_blocked:marker_probe" },
}) do
    fixture.resetDocument()
    local job = fixture.prepare(scenario.kind, scenario.reason, 5, scenario.options)
    assert(fixture.block())
    local original = job.retryAt
    assert(Life.noteWorkAccessChanged({ x = 100, y = 100, z = 0 }) == (scenario.wakes == true),
        "access notifications only wake a related route: " .. scenario.kind)
    if job.navigationRecovery then job.navigationRecovery.changed = true end
    assert(not Life.auditJobRecovery() and job.state == "blocked" and job.blocker == scenario.reason,
        "an old access flag cannot release a blocked job: " .. scenario.kind)
    assert(job.retryAt == (scenario.wakes and fixture.clock or original),
        "only a relevant access change can shorten the wait")
    assert(job.attempts == 6, "an edit does not count as verified work")
end

-- Exercise the real barricade controller and the cancellation hook. An
-- incomplete observation breaks the streak, and settlement can defer removal.
fixture.resetDocument()
local SC = LivingFellows
local resolve, cancel = Life.resolveObject, SC.Commands.cancelBaseJob
local observations = { "gone", "unloaded", "gone", "gone", "gone" }
local plan = fixture.prepare("barricade", nil, 0)
local settled = false
SC.Commands.cancelBaseJob = function() return settled, "test_settlement_pending" end
for index, observation in ipairs(observations) do
    Life.resolveObject = function()
        if observation == "unloaded" then return nil, "object_square_unloaded" end
        return nil, "object_identity_mismatch", true
    end
    local _, reason = fixture.realBarricadeUpdate(fixture.actor, {}, plan)
    assert(reason == "barricade_target_" .. observation,
        "loaded absence and an unloaded square must produce different outcomes")
    settled = index == #observations
    assert(Life.blockJob(plan.id, fixture.worker, reason))
    if not settled then
        assert(Life.job(plan.id) == plan, "one miss, an unloaded square, or unsettled work cannot remove the job")
        SC_TEST_CLOCK = plan.retryAt
        assert(Life.claimJob(fixture.worker) == plan)
    end
end
assert(Life.job(plan.id) == nil, "two confirmed misses and successful settlement remove the job")
Life.resolveObject, SC.Commands.cancelBaseJob = resolve, cancel
fixture.resetDocument()

-- A retry rule may depend on fields that only the real job carries.
-- Require the attempt count for this rule without changing shipped matching.
local summaryReason = "trap_supply_effect_uncertain"
local summaryJob = fixture.prepare("trap_supply", summaryReason, 5)
assert(fixture.block())
local matchRetryRule = Jobs.matchRetryRule
Jobs.matchRetryRule = function(phase, job, reason, ...)
    if phase == "transient" and reason == summaryReason and job.attempts == nil then return nil end
    return matchRetryRule(phase, job, reason, ...)
end
local summary = fixture.summary()
Jobs.matchRetryRule = matchRetryRule
assert(summaryJob.attempts == 6 and summary.attempts == nil and not summary.parked
    and summary.effectUncertain == true, "summary must classify the uncertain effect using the real job")

table.sort(rows)
SC_TEST_REPORT = "CAMP_JOB_RETRY types=" .. #types .. " reasons=" .. #reasons .. " rows=" .. #rows
SC_TEST_GOLDEN = table.concat(rows, "\n")
