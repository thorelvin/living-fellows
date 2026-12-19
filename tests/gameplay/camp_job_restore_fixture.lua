-- SPDX-License-Identifier: MIT
-- Camp policy and owner modules are real. The actor identities and saved
-- shapes are small deterministic substitutes for the surrounding world.
SC_TEST_LOCAL_CAPTURES = { ["SCBaseLife.lua"] = "normalizeJob", ["SCFarmWork.lua"] = "states" }

local F = {}
CampJobRestoreFixture = F
F.kinds = {
    "barricade", "build", "camp_craft", "clean", "cook", "craft_supply", "farm", "fetch",
    "forage", "gather_materials", "generator_service", "haul", "inflate_tires", "maintain",
    "preserve", "production", "radio_work", "refuel_generator", "refuel_vehicle", "repair",
    "replace_bandage", "sort", "sort_floor", "stack_logs", "trap", "trap_supply",
    "unload_vehicle", "wash_dressings", "wash_vehicle",
}
F.point = { x = 101, y = 100, z = 0 }

local function encode(value)
    local kind = type(value)
    if kind == "nil" then return "-" end
    if kind == "string" then return string.format("%q", value) end
    if kind == "number" or kind == "boolean" then return tostring(value) end
    assert(kind == "table", "unexpected observation " .. kind)
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys, function(left, right)
        if type(left) ~= type(right) then return type(left) < type(right) end
        return left < right
    end)
    local fields = {}
    for _, key in ipairs(keys) do
        fields[#fields + 1] = tostring(key) .. "=" .. encode(value[key])
    end
    return "{" .. table.concat(fields, ",") .. "}"
end
F.encode = encode

function F.tuple(...)
    local count = select("#", ...)
    local fields = {}
    for index = 1, count do fields[index] = encode((select(index, ...))) end
    return tostring(count) .. "(" .. table.concat(fields, ",") .. ")"
end

function F.record(rows, ...)
    local fields = { ... }
    assert(#fields == select("#", ...), "row contains an empty field")
    rows[#rows + 1] = table.concat(fields, "|")
end

function F.publish(name, rows)
    SC_TEST_GOLDEN = table.concat(rows, "\n")
    SC_TEST_REPORT = name .. " kinds=" .. #F.kinds .. " rows=" .. #rows
end

function F.preserveTarget(method)
    return {
        method = method or "rack", phase = "gather",
        station = { x = 101, y = 100, z = 0, objectIndex = 1, objectId = "object:42",
            objectSignature = "fixture-rack" },
        recipe = "DryHerbs", outputType = "Base.DriedParsley", produceType = "Base.Parsley",
        entries = {{ storageId = "storage:pantry", id = "lf-item:1", group = 1 }},
        outputs = { "lf-item:2" }, ovenOwned = true, nextCheck = 50,
        unknownField = "must remain outside the normalized receipt",
    }
end

function F.spec(kind)
    local key = kind or "without-type"
    local recipe = kind == "trap_supply" and "MakeWoodenBoxTrap" or "CraftTwine"
    local assigned = kind == "trap" and "trapper" or kind == "trap_supply" and "supply"
        or kind == "forage" and "forager" or kind == "camp_craft" and "crafter" or "worker"
    local target = { x = 101, y = 100, z = 0, north = false, barricadeSide = "outside" }
    if kind == "haul" then
        target.sourceCategory, target.destinationCategory = "general", "tools"
    elseif kind == "preserve" then
        target = F.preserveTarget()
    end
    return {
        id = "job:" .. key, type = kind, state = "pending", target = target,
        recipeId = recipe, assignedId = assigned, reservedBy = "former-worker", leaseUntil = 48000,
        stages = { "Frame", "Finish", "IgnoredThird" }, stageIndex = 8, face = 7,
        planId = "fixture-plan", buildKind = "wall", fallenName = "Example Name",
        fallenDisplayName = "Example Display Name", priority = 4, attempts = 3, haulScanChanges = 2,
        retryAt = 54000, updatedAt = 30000, createdAt = 21000,
        blocker = "fixture_hold", fullAlertSpoken = true,
        navigationRecovery = { step = "unblocked", visited = { first = true } },
    }
end

function F.setup()
    local SC = LivingFellows
    local Life = SC.BaseLife
    local actors = {}
    for _, id in ipairs({ "trapper", "supply", "forager", "crafter", "worker" }) do
        local actor = { id = id, x = 100, y = 100, z = 0 }
        function actor:isDead() return false end
        actors[id] = { id = id, actor = actor, recruited = true }
    end
    SC.Registry = {
        byId = function(id) return actors[id] end,
        idOf = function(actor) return actor.id end,
        recordFor = function(actor) return actors[actor.id] end,
    }
    SC_TEST_CLOCK = 100000
    Life.reset()
    local created, base = Life.create({ x = 100, y = 100, z = 0 }, "Job matrix camp")
    assert(created, base)
    assert(Life.setTrapSites({ F.point }))
    for id, role in pairs({ trapper = "trapper", supply = "trapper", forager = "forager", crafter = "trapper", worker = "farmer" }) do
        local ok, why = Life.restoreResident(id, {
            present = true, value = { actorId = id, baseId = base.id, role = role, duty = true },
        })
        assert(ok, why)
    end
    for _, kind in ipairs(F.kinds) do
        assert(SC.CampJobs.types[kind], "uncovered saved kind " .. kind)
    end
    local count = 0
    for _ in pairs(SC.CampJobs.types) do count = count + 1 end
    assert(count == #F.kinds, "job-kind matrix must cover the entire stock table")
    return Life, base, actors
end

function F.allJobs(adapt)
    local Life, base = LivingFellows.BaseLife, LivingFellows.BaseLife.active()
    local ids = {}
    for _, kind in ipairs(F.kinds) do
        local spec = F.spec(kind)
        if adapt then adapt(spec, kind) end
        local okay, job = Life.enqueueJob(spec)
        assert(okay, "fixture enqueue " .. kind .. " refused: " .. tostring(job))
        ids[kind] = job.id
    end
    assert(#base.jobs == #F.kinds, "fixture roster enrollment lost a job")
    return ids
end

function F.zone(kind, first, last)
    local Life = LivingFellows.BaseLife
    local okay, why = Life.beginZone(kind, first)
    assert(okay, why)
    local finished, zone = Life.finishZone(last, "Fixture " .. kind)
    assert(finished, zone)
    return zone
end
