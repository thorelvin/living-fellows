# SPDX-License-Identifier: MIT
local F = CampWorkerLoop

local function cancel(name, setup)
    F.case("cancel/" .. name, setup, "cancel")
end

local function working(ctx, kind, options)
    options = options or {}
    options.assigned, options.lease, options.active = true, true, true
    local row = ctx.job(kind or "repair", options)
    ctx.state.phase = "working"
    return row
end

local function refuse(ctx, module, method, reason)
    ctx.spy(module, method, false, reason or "cancel_refused")
end

local function throw(ctx, module, method)
    ctx.spy(module, method, function() error("cancel_threw") end)
end

cancel("idle/staying", function() end)
cancel("idle/departing", function(ctx)
    ctx.cancelReason = "left_base_duty"
    ctx.clearState()
end)
cancel("idle/no-reason", function(ctx)
    ctx.cancelReason = nil
    ctx.clearState()
end)
cancel("lease/staying", function(ctx) working(ctx) end)
cancel("lease/departing", function(ctx)
    working(ctx)
    ctx.cancelReason = "expedition_departure_preparation"
end)
cancel("lease/belongs-to-someone-else", function(ctx)
    local row = working(ctx)
    row.reservedBy = "other"
end)
cancel("lease/without-worker-state", function(ctx)
    working(ctx)
    ctx.clearState()
end)

local participants = {
    { "MedicalVisits", "cancelActor" },
    { "BandageWashing", "cancelActor" },
    { "LogYard", "cancelActorUnstack" },
    { "RadioWork", "pause" },
    { "FloorSort", "cancelActor" },
    { "Preserve", "cancelActor" },
    { "ChefWork", "cancelActor" },
    { "FishingNets", "cancel" },
    { "Fishing", "cancel" },
    { "GatherWork", "cancelActor" },
    { "Production", "cancelActor" },
    { "FarmWork", "cancelActor" },
}
for _, participant in ipairs(participants) do
    local module, method = participant[1], participant[2]
    cancel("participant/" .. module .. "/false", function(ctx)
        working(ctx)
        refuse(ctx, module, method)
    end)
end
for _, module in ipairs({ "GatherWork", "Production", "FarmWork" }) do
    local owner = module
    cancel("participant/" .. owner .. "/throws", function(ctx)
        working(ctx)
        throw(ctx, owner, "cancelActor")
    end)
end
cancel("participant/FloorSort/no-reason", function(ctx)
    working(ctx)
    ctx.spy("FloorSort", "cancelActor", false)
end)

cancel("owner/missing-active-floor", function(ctx)
    working(ctx, "sort_floor", { target = { floorCargo = { owner = ctx.id } } })
    ctx.dropModule("FloorSort")
end)
cancel("owner/missing-floor-direct-method", function(ctx)
    working(ctx, "sort_floor", { target = { floorCargo = { owner = ctx.id } } })
    ctx.override(ctx.SC.FloorSort, "cancel", nil)
end)
cancel("owner/missing-loaded-medical-visit", function(ctx)
    ctx.job("replace_bandage", {
        target = { patientId = "patient", medicalVisit = { owner = ctx.id, phase = "treating" } },
    })
    ctx.clearState()
    ctx.dropModule("MedicalVisits")
end)
cancel("owner/missing-idle-and-unrelated", function(ctx)
    ctx.job("replace_bandage", { target = { patientId = "patient" } })
    working(ctx)
    ctx.dropModule("MedicalVisits")
end)
cancel("owner/missing-loaded-stack", function(ctx)
    ctx.job("stack_logs", { assigned = true, target = { logs = { 77 } } })
    ctx.clearState()
    ctx.dropModule("LogYard")
end)

local function savedSort(ctx, loaded)
    local row = working(ctx, "sort", { target = { stockBatch = { owner = ctx.id, items = { 77 } } } })
    if loaded then ctx.clearState() end
    ctx.spy("SortBatch", "savedForActor", row)
    return row
end

cancel("loaded-sort/restore-refuses", function(ctx)
    savedSort(ctx, true)
    refuse(ctx, "SortBatch", "restoreState")
end)
cancel("loaded-sort/return-to-source", function(ctx)
    local row = savedSort(ctx, true)
    ctx.spy("SortBatch", "restoreState", function(_, state, saved)
        assert(state.jobId == row.id and saved == row)
        state.cargo = { batch = saved.target.stockBatch }
        return true
    end)
    ctx.spy("SortBatch", "returnCargo", true)
end)
local function staleSort(ctx, departing, retained)
    local row = savedSort(ctx, true)
    if departing then ctx.cancelReason = "expedition_wood_preparation" end
    ctx.spy("SortBatch", "restoreState", function(_, state, saved, allowStale)
        assert(state.jobId == row.id and saved == row)
        if not allowStale then return false, "haul_source_marker_missing" end
        state.cargo = { batch = saved.target.stockBatch }
        return true
    end)
    ctx.spy("WorkTransport", "retainBaseCargo", retained, retained and "base_cargo_retained" or "retention_refused")
end
cancel("loaded-sort/stale-source-staying", function(ctx) staleSort(ctx, false, true) end)
cancel("loaded-sort/stale-source-departing", function(ctx) staleSort(ctx, true, true) end)
cancel("loaded-sort/stale-source-departure-refused", function(ctx) staleSort(ctx, true, false) end)

local function runtimeSort(ctx, departing, failure)
    local row = working(ctx, "sort")
    if departing then ctx.cancelReason = "expedition_fishing_preparation" end
    ctx.state.cargo, ctx.state.transfer = { batch = { owner = ctx.id }, jobId = row.id }, {}
    ctx.spy("SortBatch", "returnCargo", failure == nil, failure)
    ctx.spy("WorkTransport", "retainBaseCargo", true)
end
cancel("runtime-cargo/settles", function(ctx) runtimeSort(ctx, false) end)
cancel("runtime-cargo/stays-on-refusal", function(ctx) runtimeSort(ctx, false, "destination_full") end)
cancel("runtime-cargo/stale-departure-retains", function(ctx)
    runtimeSort(ctx, true, "haul_cargo_owner_unknown")
end)
cancel("runtime-cargo/throws-during-return", function(ctx)
    runtimeSort(ctx, true)
    throw(ctx, "SortBatch", "returnCargo")
end)

local function stackExit(ctx, stopped, reason)
    ctx.job("stack_logs", { assigned = true, target = { logs = { 77 } } })
    ctx.clearState()
    ctx.cancelReason = "left_base_duty"
    ctx.spy("LogYard", "cancel", stopped, reason)
end
cancel("loaded-stack/departure-retains", function(ctx) stackExit(ctx, true, "base_cargo_retained") end)
cancel("loaded-stack/departure-refused", function(ctx) stackExit(ctx, false, "stack_refused") end)

cancel("storage-visual/owner-changed", function(ctx)
    working(ctx, "sort")
    ctx.state.storageTransferVisual = { actor = ctx.player, token = "loot" }
end)
cancel("storage-visual/owned-visual-refused", function(ctx)
    working(ctx, "sort")
    ctx.state.storageTransferVisual = { actor = ctx.actor, token = "loot" }
    refuse(ctx, "NativeActions", "cancelVisualOwned")
end)
cancel("storage-visual/owned-visual-clears", function(ctx)
    working(ctx, "sort")
    ctx.state.storageTransferVisual = { actor = ctx.actor, token = "loot" }
    ctx.spy("NativeActions", "cancelVisualOwned", true)
end)
cancel("floor/loaded-cargo-refuses", function(ctx)
    working(ctx, "sort_floor", { target = { floorCargo = { owner = ctx.id } } })
    refuse(ctx, "FloorSort", "cancel")
end)
cancel("floor/pause-refuses-at-release", function(ctx)
    working(ctx, "sort_floor")
    refuse(ctx, "FloorSort", "pauseJob")
end)

local function cleaning(ctx)
    return working(ctx, "clean", {
        target = { cleanLoans = { tool = { itemId = 77, sourceStorageId = "storage:missing" } } },
    })
end
cancel("cleaning/quiet-cleaner-refuses", function(ctx)
    cleaning(ctx)
    ctx.spy("Downtime", "peek", { active = { kind = "clean_base" } })
    refuse(ctx, "Downtime", "cancel")
end)
cancel("cleaning/loan-source-unloaded", function(ctx)
    cleaning(ctx)
    ctx.spy("BaseLife", "storage", { id = "storage:missing" })
    ctx.spy("BaseLife", "resolveContainer", nil)
end)
cancel("cleaning/marked-source-removed", function(ctx)
    cleaning(ctx)
    ctx.spy("Downtime", "peek", { active = { kind = "clean_base" } })
    ctx.spy("Downtime", "cancel", true)
end)
cancel("cleaning/native-work-refuses", function(ctx)
    local row = cleaning(ctx)
    ctx.spy("NativeActions", "workJobId", row.id)
    ctx.spy("NativeActions", "workKind", "cleaning_blood")
    refuse(ctx, "NativeActions", "cancelWork")
end)

local function exactCargo(ctx)
    ctx.cancelReason = "left_base_duty"
    return working(ctx, "refuel_vehicle", { target = { stage = "selected", itemId = 77 } })
end
cancel("exact-cargo/owner-refuses", function(ctx)
    exactCargo(ctx)
    refuse(ctx, "VehicleRefuel", "cancel")
end)
cancel("exact-cargo/owner-retains", function(ctx)
    exactCargo(ctx)
    ctx.spy("VehicleRefuel", "cancel", true, "base_cargo_retained")
end)
cancel("exact-cargo/owner-refuses-at-release", function(ctx)
    exactCargo(ctx)
    local attempts = 0
    ctx.spy("VehicleRefuel", "cancel", function()
        attempts = attempts + 1
        return attempts == 1, attempts > 1 and "lease_release_refused" or nil
    end)
end)
cancel("exact-cargo/owner-unavailable", function(ctx)
    exactCargo(ctx)
    ctx.dropModule("VehicleRefuel")
end)

cancel("native-build/clears-owned-action", function(ctx)
    working(ctx, "build")
    ctx.state.action = {}
end)
cancel("guard/clears-own-patrol", function(ctx)
    working(ctx)
    ctx.state.guardPatrolTarget, ctx.state.guardPatrolKey = { x = 100, y = 100, z = 0 }, "post"
    ctx.spy("Navigation", "peek", { goalAction = "base_guard_patrol" })
end)
cancel("guard/keeps-other-route", function(ctx)
    working(ctx)
    ctx.state.guardPatrolTarget, ctx.state.guardPatrolKey = { x = 100, y = 100, z = 0 }, "post"
    ctx.spy("Navigation", "peek", { goalAction = "base_work" })
end)

-- The fixture uses the real registry, including the persisted aliases.
local kinds = {
    "barricade", "build", "camp_craft", "clean", "cook", "craft_supply", "farm", "fetch",
    "forage", "gather_materials", "generator_service", "haul", "inflate_tires", "maintain",
    "preserve", "production", "radio_work", "refuel_generator", "refuel_vehicle", "repair",
    "replace_bandage", "sort", "sort_floor", "stack_logs", "trap", "trap_supply",
    "unload_vehicle", "wash_dressings", "wash_vehicle",
}
for _, kind in ipairs(kinds) do
    local jobType = kind
    cancel("job/" .. jobType, function(ctx)
        working(ctx, jobType)
    end)
end

cancel("job/medical-visit", function(ctx)
    working(ctx, "replace_bandage", {
        target = { patientId = "patient", medicalVisit = { owner = ctx.id, phase = "treating" } },
    })
end)
cancel("job/wash-dressings-loaded-batch", function(ctx)
    working(ctx, "wash_dressings", { target = { dressingBatch = { owner = ctx.id, id = "batch" } } })
end)
