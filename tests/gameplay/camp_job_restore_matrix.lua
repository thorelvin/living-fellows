-- SPDX-License-Identifier: MIT
local F = CampJobRestoreFixture
local normalizeJob = assert(SC_TEST_CAPTURED_LOCALS.SCBaseLife.normalizeJob)
local rows = {}

local function observe(kind, name, adapt)
    local Life, base = F.setup()
    local spec = F.spec(kind)
    if adapt then adapt(spec, Life, base) end
    local serialized = F.encode(spec)
    local normalized = normalizeJob(spec)
    local saved = Life.export()
    saved.bases[base.id].jobs = { spec }
    local result = F.tuple(Life.enqueueJob(spec))
    assert(F.encode(spec) == serialized, "enqueue changed its source record")
    local restoreOkay, restore = Life.restore(saved)
    local recovered = restoreOkay and spec.id and Life.job(spec.id) or nil
    local gate = restoreOkay and F.tuple(restoreOkay, recovered) or F.tuple(restoreOkay, restore)
    assert(F.encode(spec) == serialized, "restore changed its source record")
    F.record(rows, tostring(kind), name, F.encode(normalized), gate, result)
end

local function missing(field)
    return function(spec) spec[field] = nil end
end

local function state(value)
    return function(spec) spec.state = value end
end

local function fill(container, count)
    for index = 1, count do container["padding" .. index] = index end
end

local function oversized(spec)
    if spec.type == "preserve" then
        local entries = spec.target.entries
        for index = 2, 21 do
            entries[index] = { storageId = "storage:pantry", id = "lf-item:" .. index, group = 1 }
        end
    else
        fill(spec.target, 201)
    end
end

for _, kind in ipairs(F.kinds) do
    observe(kind, "valid")
    for _, field in ipairs({ "id", "type", "state", "target", "assignedId", "recipeId" }) do
        observe(kind, "missing-" .. field, missing(field))
    end
    for _, value in ipairs({ "active", "reserved", "manual", "blocked" }) do
        observe(kind, value, state(value))
    end
    observe(kind, "oversized-target", oversized)
end

do
    local Life = F.setup()
    local unknown = F.spec("unknown_kind")
    F.record(rows, "unknown_kind", "valid-unknown", F.encode(normalizeJob(unknown)), "-",
        F.tuple(Life.enqueueJob(unknown)))
end
observe("haul", "ordinary-alias", function(spec)
    spec.target.sourceCategory, spec.target.destinationCategory = nil, nil
end)
observe("build", "historical-terminal", state("completed"))
observe("barricade", "historical-terminal", state("cancelled"))
observe("build", "bad-id", function(spec) spec.id = "not-a-job" end)
observe("build", "bad-state", state("bad_state"))
for _, kind in ipairs({ "camp_craft", "forage", "trap", "trap_supply" }) do
    for _, coordinate in ipairs({ "x", "y", "z" }) do
        observe(kind, "missing-target-" .. coordinate, function(spec) spec.target[coordinate] = nil end)
    end
end
observe("forage", "foreign-role", function(spec) spec.assignedId = "worker" end)
observe("forage", "upstairs-pick", function(spec) spec.target.z = 1 end)
observe("forage", "upstairs-store", function(spec, _, base)
    base.zones[#base.zones + 1] = { id = "zone:upper", kind = "area", x1 = 98, x2 = 105, y1 = 98, y2 = 105, z = 1 }
    spec.target.z, spec.target.store = 1, true
end)
observe("forage", "target-out-of-reach", function(spec) spec.target.x = 1000 end)
observe("trap", "site-not-marked", function(spec) spec.target.x = 102 end)
observe("trap", "trap-without-trapper", function(spec) spec.assignedId = "worker" end)
observe("trap_supply", "bad-recipe", function(spec) spec.recipeId = "RecipeNotKnown" end)
observe("camp_craft", "bad-recipe", function(spec) spec.recipeId = "RecipeNotKnown" end)

for _, kind in ipairs({ "cook", "sort", "sort_floor", "haul" }) do
    observe(kind, "mid-size-target", function(spec) fill(spec.target, 70) end)
end
for _, kind in ipairs({ "sort", "sort_floor", "haul" }) do
    for _, length in ipairs({ 20, 21 }) do
        observe(kind, "batch-ids-" .. length, function(spec)
            local ids = {}
            for index = 1, length do ids[index] = index + 1000 end
            spec.target[kind == "sort_floor" and "floorStack" or "stockBatch"] = { ids = ids, phase = "deposit" }
            fill(spec.target, 43)
        end)
    end
end
for _, field in ipairs({ "method", "phase", "station", "outputType", "recipe", "produceType", "entries" }) do
    observe("preserve", "receipt-missing-" .. field, function(spec) spec.target[field] = nil end)
end
observe("preserve", "receipt-missing-object", function(spec) spec.target.station.objectId = nil end)
observe("preserve", "receipt-missing-station-x", function(spec) spec.target.station.x = nil end)
observe("preserve", "receipt-missing-station-y", function(spec) spec.target.station.y = nil end)
observe("preserve", "receipt-missing-station-z", function(spec) spec.target.station.z = nil end)
for _, field in ipairs({ "storageId", "id", "group" }) do
    observe("preserve", "entry-missing-" .. field, function(spec) spec.target.entries[1][field] = nil end)
end
observe("preserve", "valid-jar", function(spec) spec.target = F.preserveTarget("jar") end)
observe("preserve", "sparse-entries", function(spec)
    spec.target.entries[3] = { storageId = "storage:pantry", id = "lf-item:3", group = 1 }
end)
observe("preserve", "duplicate-entry", function(spec) spec.target.entries[2] = spec.target.entries[1] end)
observe("preserve", "invalid-phase", function(spec) spec.target.phase = "no_such_phase" end)
observe("preserve", "duplicate-output", function(spec) spec.target.outputs[2] = spec.target.outputs[1] end)

local function enqueueOnly(name, spec, prepare)
    local Life = F.setup()
    prepare(Life)
    F.record(rows, tostring(spec.type), name, "-", "-", F.tuple(Life.enqueueJob(spec)))
end
enqueueOnly("base-missing", F.spec("fetch"), function(Life) Life.reset() end)
enqueueOnly("job-limit", F.spec("fetch"), function(Life)
    for _ = 1, LivingFellows.GameplayUtil.config("baseMaxJobs") do
        assert(Life.enqueueJob(F.spec("fetch")))
    end
end)
for _, kind in ipairs({ "trap", "trap_supply", "camp_craft", "forage" }) do
    enqueueOnly("already-queued", F.spec(kind), function(Life)
        assert(Life.enqueueJob(F.spec(kind)))
    end)
end

F.publish("CAMP_JOB_RESTORE_MATRIX_PASS", rows)
