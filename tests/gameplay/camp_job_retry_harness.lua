-- SPDX-License-Identifier: MIT
local fixture = SC_TEST_RETRY_FIXTURE()
local Life = fixture.life
local Jobs = LivingFellows.CampJobs
local rows, gaps = {}, {}
local history = { { "first", 0 }, { "sixth", 5 }, { "after-park", 6 } }
local uncertainMarkers = {
    "uncertain", "unverified", "unreadable", "outcome_unknown", "receipt",
    "owner_unknown", "marker", "ambiguous", "chef_native", "restart_needs_recovery", "fire_spread",
}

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

local function uncertain(job)
    if job.type == "cook" and job.blocker == "chef_native_action_missing" then return false end
    for _, marker in ipairs(uncertainMarkers) do
        if string.find(job.blocker or "", marker, 1, true) then return true end
    end
    return false
end

local function observe(kind, reason, label, attempts, options)
    local job = fixture.prepare(kind, reason, attempts, options)
    local key = serialize(kind, options and options.reasonLabel or reason, label)
    assert(fixture.block(), "BaseWork did not block " .. key .. " (" .. encode(job.state) .. ")")

    local now, at = fixture.clock, job.retryAt
    local parked, auto = Life.jobParked(job), Life.jobAutoRetry(job)
    if parked and auto then
        local _, floor = Jobs.retryDelay(job, job.blocker)
        assert(floor == nil, "auto-retrying parked job carries a retry floor: " .. key)
    end
    local summary = fixture.summary()
    local before, due = fixture.claimAt(at - 1), fixture.claimAt(at)
    local priorityBefore, priorityDue = fixture.priorityAt(at - 1), fixture.priorityAt(at)
    local gap
    -- Preservation can run outside Review. Gather and production retries
    -- belong to their parent order. T1 governs other uncertain camp retries.
    local preserveOutsideReview = kind == "preserve" and job.target.phase ~= "review"
    local parentOrderOwnsRetry = Jobs.definition(kind).orderFamily ~= nil and job.target.orderId ~= nil
    if attempts >= 5 and uncertain(job) and (due or job.attempts < 6)
        and not preserveOutsideReview and not parentOrderOwnsRetry then
        gap = "T1"
        gaps[#gaps + 1] = key .. " | " .. gap
    end
    SC_TEST_CLOCK = now
    local count, delay, blocker, scans = job.attempts, at - now, job.blocker, job.haulScanChanges
    local capture = options and options.captureAnimalReason and encode(fixture.animalReason) or nil
    local retried, result = Life.retryJob(job.id)
    rows[#rows + 1] = key .. " -> " .. serialize(count, delay, parked, auto, before, due,
        summary.parked, summary.autoRetry, summary.retryRemainingMs, retried, result,
        priorityBefore, priorityDue, scans, blocker, capture, gap)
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
    local delay = hit <= 3 and 2000 or 180000
    assert(crowdJob.attempts == 0 and crowdJob.retryAt - fixture.clock == delay,
        "persistent crowd must slow after three quick retries without counting failures")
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
            and job.retryAt - fixture.clock == 10000 * 2 ^ attempts, "ordinary backoff for " .. reason)
    end
end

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
special("cook", "chef_supply_missing", "custom-parked-delay", { blockedRetryMs = 240000 })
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

-- Observe the real access-change and recovery entry points on parked jobs.
-- The false cases pin which jobs are excluded from route recovery.
for _, scenario in ipairs({
    { "barricade", "no_path", nil, "actual-route" },
    { "radio_work", "radio_work_unavailable", { radioAbsent = true }, "radio-not-route" },
    { "preserve", "preserve_receipt_unverified", { target = { phase = "review" } }, "review-not-route" },
}) do
    local kind, reason, options, label = scenario[1], scenario[2], scenario[3], scenario[4]
    local job = fixture.prepare(kind, reason, 5, options)
    assert(fixture.block(), label)
    local changed = Life.noteWorkAccessChanged({ x = 100, y = 100, z = 0 })
    local ran, why = Life.auditJobRecovery()
    rows[#rows + 1] = serialize(kind, reason, label) .. " -> "
        .. serialize(changed, ran, why, job.state, job.navigationRecovery and job.navigationRecovery.rearmed)
end

-- A route reason can also match the unresolved-outcome policy. Neither a
-- fresh access notification nor a saved access change may reopen that job.
local rejected = {}
for _, kind in ipairs({ "camp_craft", "forage", "trap_supply" }) do
    local reason = "path_blocked:marker_probe"
    local job = fixture.prepare(kind, reason, 5)
    assert(fixture.block() and Life.jobParked(job) and not Life.jobAutoRetry(job),
        "expected an uncertain parked route failure for " .. kind)
    local retryAt = job.retryAt
    local changed = Life.noteWorkAccessChanged({ x = 100, y = 100, z = 0 })
    local ran = Life.auditJobRecovery()
    if changed or ran or job.state ~= "blocked" then
        rejected[#rejected + 1] = kind .. " access rearmed=" .. tostring(ran)
    else
        job.navigationRecovery.changed = true
        ran = Life.auditJobRecovery()
        if ran or job.state ~= "blocked" or job.attempts ~= 6 or job.retryAt ~= retryAt or job.blocker ~= reason then
            rejected[#rejected + 1] = kind .. " saved access change rearmed=" .. tostring(ran)
        else
            local retried = Life.retryJob(job.id)
            assert(retried and job.state == "pending", "manual Retry remains available for " .. kind)
        end
    end
end
assert(#rejected == 0, "uncertain parked route requires manual Retry: " .. table.concat(rejected, ", "))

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
assert(summaryJob.attempts == 6 and summary.attempts == nil and summary.parked
    and summary.effectUncertain == true, "summary must classify the uncertain effect using the real job")

table.sort(rows)
table.sort(gaps)
local gapRows = table.concat(gaps, "\n")
if SC_TEST_MATRIX_RAW then
    SC_TEST_REPORT = "CAMP_JOB_RETRY_GAPS_BEGIN\n" .. gapRows .. "\nCAMP_JOB_RETRY_GAPS_END"
else
    local known = string.gsub(assert(SC_TEST_JOB_RETRY_GAPS), "\n$", "")
    if gapRows ~= known then
        local expected, observed = {}, {}
        for row in string.gmatch(known, "[^\r\n]+") do expected[row] = true end
        for _, row in ipairs(gaps) do
            assert(expected[row], "new retry gap " .. row)
            observed[row] = true
        end
        for row in pairs(expected) do assert(observed[row], "closed retry gap " .. row) end
        error("retry gaps are not in canonical order")
    end
    SC_TEST_REPORT = "CAMP_JOB_RETRY types=" .. #types .. " reasons=" .. #reasons
        .. " rows=" .. #rows .. " known_gaps=" .. #gaps
end
SC_TEST_GOLDEN = table.concat(rows, "\n")
