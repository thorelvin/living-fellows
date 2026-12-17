-- SPDX-License-Identifier: MIT
local F = CampWorkerLoop

local function point()
    return { x = 100, y = 100, z = 0 }
end

local function preservationTarget()
    return {
        method = "rack", phase = "gather",
        station = { x = 100, y = 100, z = 0, objectId = "object:worker-loop-rack" },
        recipe = "DryBasil", produceType = "Base.Basil", outputType = "Base.BasilDried",
        entries = { { id = "lf-item:basil", storageId = "storage:preserve", group = 1 } },
    }
end

local function assign(ctx, descriptor, target)
    local kind, role = descriptor.kind, descriptor.role
    if role then ctx.configureRole(role, true) end
    target = target or (descriptor.target and descriptor.target()) or point()
    if kind == "trap" then
        assert(ctx.life.setTrapSites({ target }), "fixture trap site could not be set")
    elseif kind == "camp_craft" then
        ctx.spy("CampCraft", "allows", true)
    end
    local job = ctx.job(kind, {
        assigned = true, lease = true, target = target, recipeId = descriptor.recipeId,
    })
    ctx.state.jobId = job.id
    if kind == "sort_floor" then ctx.state.floorCandidate = {} end
    return job
end

local function ownerUpdate(ctx, descriptor, job, result)
    ctx.spy(descriptor.owner, "update", function(actor, state, current, ...)
        local label = "job dispatch " .. descriptor.kind
        assert(actor == ctx.actor and state == ctx.state and current == job, label)
        local extra = descriptor.arg
        assert(select("#", ...) == (extra and 1 or 0), label .. " argument count")
        if extra then assert(select(1, ...) == ctx[extra], label .. " argument " .. extra) end
        return result()
    end)
end

local function descriptor(kind, owner, arg, role, completion, target)
    return { kind = kind, owner = owner, arg = arg, role = role,
        completion = completion, target = target }
end

local trap = descriptor("trap", "TrapperWork", "player", "trapper", "controller")
local forage = descriptor("forage", "ForagerWork", "player", "forager", "controller")
local cook = descriptor("cook", "ChefWork", "player", "chef", "controller")
local preserve = descriptor("preserve", "Preserve", "player", "chef", "controller", preservationTarget)
local radio = descriptor("radio_work", "RadioWork", nil, nil, "controller")
local production = descriptor("production", "Production", "runtime", nil, "owner")
local fuelCar = descriptor("refuel_vehicle", "VehicleRefuel", nil, nil, "controller")
local fuelGenerator = descriptor("refuel_generator", "GeneratorRefuel", nil, nil, "controller")
local inflate = descriptor("inflate_tires", "VehicleUpkeep", nil, nil, "controller")
local washCar = descriptor("wash_vehicle", "VehicleUpkeep", nil, nil, "controller")
local floor = descriptor("sort_floor", "FloorSort", nil, nil, "controller")
local unload = descriptor("unload_vehicle", "VehicleUnload", nil, nil, "controller")
local transfer = descriptor("sort", "SortBatch", nil, nil, "owner")
local function patientTarget()
    return { x = 100, y = 100, z = 0, patientId = "patient" }
end
local visit = descriptor("replace_bandage", "MedicalVisits", "runtime", "medic", "controller", patientTarget)

local function completionResult(ctx, entry, job)
    if entry.completion == "owner" then
        assert(ctx.life.completeJob(job.id, ctx.id, "owner_completed"), entry.kind .. " owner completion failed")
        return true, "owner_completed"
    end
    return true, "controller_completed", false, true
end

-- Terminal and no-progress results are independent of the owner-completion flag.
-- Owners that complete their own jobs simulate that callback on the real lease.
local owners = {
    radio, descriptor("gather_materials", "GatherWork", nil, nil, "owner"), production,
    descriptor("farm", "FarmWork", "runtime", "farmer", "owner"), forage, trap, cook, preserve,
    descriptor("stack_logs", "LogYard", nil, nil, "controller"),
    unload, fuelCar, descriptor("generator_service", "GeneratorServices", nil, nil, "controller"),
    fuelGenerator, inflate, washCar,
    descriptor("wash_dressings", "BandageWashing", "runtime", "medic", "controller"), floor, transfer, visit,
}
for _, entry in ipairs(owners) do
    local label = entry.owner == "MedicalVisits" and "medical-visit" or entry.kind
    local prefix = "dispatch/" .. label .. "/"
    F.case(prefix .. "handled", function(ctx)
        local job = assign(ctx, entry)
        ownerUpdate(ctx, entry, job, function() return true, "owner_working" end)
    end)
    F.case(prefix .. "completed", function(ctx)
        local job = assign(ctx, entry)
        ownerUpdate(ctx, entry, job, function() return completionResult(ctx, entry, job) end)
    end)
    F.case(prefix .. "terminal-blocked", function(ctx)
        local job = assign(ctx, entry)
        ownerUpdate(ctx, entry, job, function() return false, "owner_blocked", true end)
    end)
    F.case(prefix .. "unhandled", function(ctx)
        local job = assign(ctx, entry)
        ownerUpdate(ctx, entry, job, function() return false, "owner_unhandled", false end)
    end)
    F.case(prefix .. "owner-missing", function(ctx)
        assign(ctx, entry)
        ctx.dropModule(entry.owner)
    end)
    F.case(prefix .. "method-missing", function(ctx)
        assign(ctx, entry)
        ctx.override(ctx.SC[entry.owner], "update", nil)
    end)
end

F.case("dispatch/radio_work/owner-completed-before-return", function(ctx)
    local job = assign(ctx, radio)
    ownerUpdate(ctx, radio, job, function()
        assert(ctx.life.completeJob(job.id, ctx.id, "radio_owner_completed"), "radio owner completion failed")
        return true, "radio_owner_completed", false, true
    end)
end)

local function building(ctx)
    local job = assign(ctx, { kind = "build", role = "builder", recipeId = "WorkerLoopTest" })
    local target = ctx.square(job.target.x, job.target.y, job.target.z)
    ctx.spy("GameplayUtil", "loadedSquare", target)
    ctx.spy("BaseWork", "recipeInfo", {})
    ctx.state.phase = "building"
    ctx.state.action = {}
    return target
end

F.case("dispatch/build/handled", function(ctx)
    building(ctx)
    ctx.override(_G, "ISTimedActionQueue", { getTimedActionQueue = function(actor)
        assert(actor == ctx.actor, "build action queue actor")
        return { current = ctx.state.action }
    end })
end)

F.case("dispatch/build/completed", function(ctx)
    building(ctx)
    ctx.state.action.scCompleted = true
    ctx.state.buildSpriteName = "fixtures_worker_loop"
    ctx.spy("GameplayUtil", "squareObjects", function(_, visitObject)
        visitObject({ getSprite = function()
            return { getName = function() return "fixtures_worker_loop" end }
        end })
    end)
end)

F.case("dispatch/build/terminal-blocked", function(ctx)
    building(ctx)
    ctx.spy("GameplayUtil", "loadedSquare", nil)
end)

F.case("dispatch/build/terminal-missing-recipe", function(ctx)
    building(ctx)
    ctx.spy("BaseWork", "recipeInfo", nil)
end)

local function barricade(ctx, full)
    assign(ctx, { kind = "barricade", role = "builder" })
    local attached = full and { canAddPlank = function() return false end }
    ctx.spy("BaseLife", "resolveObject", { getBarricadeOnSameSquare = function() return attached end })
end

F.case("dispatch/barricade/handled", function(ctx)
    barricade(ctx)
    ctx.spy("Commands", "issue", true, "barricade_issued")
end)

F.case("dispatch/barricade/completed", function(ctx)
    barricade(ctx, true)
end)

F.case("dispatch/barricade/terminal-blocked", function(ctx)
    barricade(ctx)
    ctx.spy("Commands", "issue", false, "barricade_rejected")
end)

F.case("dispatch/barricade/owner-missing", function(ctx)
    barricade(ctx)
    ctx.dropModule("Commands")
end)

local function cleaning(ctx, stained)
    local job = assign(ctx, { kind = "clean" })
    local target = ctx.square(job.target.x, job.target.y, job.target.z)
    target.haveStains = function() return stained end
    ctx.spy("GameplayUtil", "gridSquare", target)
    return target
end

local function activeCleaning(ctx, handled, reason)
    local target = cleaning(ctx, true)
    ctx.spy("Downtime", "peek", { active = { kind = "clean_base" } })
    ctx.spy("Downtime", "update", function(actor, player, runtime, kind, square)
        assert(actor == ctx.actor and player == ctx.player and runtime == ctx.runtime, "downtime dispatch arguments")
        assert(kind == "clean_base" and square == target, "cleaning task and square")
        return handled, reason
    end)
end

F.case("dispatch/clean/handled", function(ctx)
    activeCleaning(ctx, true, "cleaning")
end)

F.case("dispatch/clean/unhandled", function(ctx)
    activeCleaning(ctx, false, "cleaning_pose_wait")
end)

F.case("dispatch/clean/completed", function(ctx)
    cleaning(ctx, false)
end)

F.case("dispatch/clean/terminal-blocked", function(ctx)
    cleaning(ctx, false)
    ctx.spy("GameplayUtil", "gridSquare", nil)
end)

F.case("dispatch/clean/owner-missing", function(ctx)
    cleaning(ctx, true)
    ctx.dropModule("Downtime")
end)

local function selfCare(ctx, ok, reason)
    assign(ctx, { kind = "replace_bandage", role = "medic" })
    ctx.spy("Medical", "replaceDirtyBandage", ok, reason)
end

F.case("dispatch/medical-self/handled", function(ctx)
    selfCare(ctx, true, "bandage_pending")
end)

for _, reason in ipairs({ "bandaged", "stitches_removed", "splint_removed", "no_treatable_wound" }) do
    F.case("dispatch/medical-self/" .. reason, function(ctx)
        selfCare(ctx, reason ~= "no_treatable_wound", reason)
    end)
end

F.case("dispatch/medical-self/terminal-blocked", function(ctx)
    selfCare(ctx, false, "medical_supplies_missing")
end)

F.case("dispatch/medical-self/unhandled", function(ctx)
    selfCare(ctx, false, "medical_treatment_pending")
    ctx.spy("Medical", "peek", {})
end)

F.case("dispatch/medical-self/owner-missing", function(ctx)
    selfCare(ctx, false, "medical_supplies_missing")
    ctx.dropModule("Medical")
end)

local function chore(ctx, handled, reason)
    assign(ctx, { kind = "repair" })
    ctx.spy("Downtime", "update", function(actor, player, runtime, desired)
        assert(actor == ctx.actor and player == ctx.player and runtime == ctx.runtime, "downtime dispatch arguments")
        assert(desired == "repair", "repair chore kind")
        return handled, reason
    end)
end

F.case("dispatch/downtime-chore/handled", function(ctx)
    chore(ctx, true, "repairing")
end)

F.case("dispatch/downtime-chore/completed", function(ctx)
    chore(ctx, true, "repairing")
    local exported = 0
    ctx.spy("Commands", "export", function()
        exported = exported + 1
        return { lastDowntime = { kind = "repair", completedAt = exported } }
    end)
end)

F.case("dispatch/downtime-chore/unhandled", function(ctx)
    chore(ctx, false, "stable_idle")
end)

F.case("dispatch/downtime-chore/terminal-blocked", function(ctx)
    chore(ctx, false, "stable_idle")
    ctx.state.choreKind, ctx.state.choreStartedAt = "repair", -1000000
end)

F.case("dispatch/downtime-chore/owner-missing", function(ctx)
    chore(ctx, false, "stable_idle")
    ctx.dropModule("Downtime")
end)

local function retry(name, entry, reason, afterSetup, terminal)
    F.case("retry/" .. name, function(ctx)
        local job = assign(ctx, entry)
        ownerUpdate(ctx, entry, job, function() return false, reason, terminal ~= false end)
        if afterSetup then afterSetup(ctx, job) end
    end)
end

for _, reason in ipairs({
    "chef_restart_needs_recovery", "chef_fire_recovery_required", "chef_supply_receipt_unavailable",
    "chef_pasta_outcome_unknown", "chef_native_action_missing", "chef_native_queue_rejected", "chef_heating_receipt_missing",
}) do
    retry(reason, cook, reason)
end

for _, fuelCase in ipairs({
    { fuelCar, "car_refuel_conservation_uncertain", "car_refuel_receipt_unreadable", "car_fuel_tank_missing" },
    { fuelGenerator, "generator_refuel_marker_uncertain", "generator_refuel_receipt_unreadable", "generator_missing" },
    { inflate, "tire_pressure_uncertain", "upkeep_receipt_unreadable", "base_tire_pump_missing" },
    { washCar, "wash_consumption_uncertain", "wash_receipt_unreadable", "base_wash_water_missing" },
}) do
    for i = 2, #fuelCase do
        retry(fuelCase[1].kind .. "/" .. fuelCase[i], fuelCase[1], fuelCase[i], function(_, job)
            -- Disable the empty-preparation exception for the missing-supply row.
            job.target.stage = "working"
        end)
    end
end
retry("upkeep/empty-preparation-supply", inflate, "base_tire_pump_missing")
retry("upkeep/empty-preparation-sink", washCar, "base_wash_sink_missing")
retry("default", production, "production_no_result")

local craft = descriptor("camp_craft", "TrapCraftWork", "player", "forager", "controller")
craft.recipeId = "CraftTwine"
retry("craft/unstarted-cancel", craft, "craft_source_gone")
retry("craft/started-block", craft, "craft_source_gone", function(_, job) job.target.started = true end)
retry("craft/settlement-block", craft, "craft_source_gone", function(_, job) job.target.settle = true end)

retry("radio/pause-refusal", radio, "radio_owner_refused", function(ctx)
    ctx.spy("RadioWork", "pauseJob", false, "radio_pause_waiting")
end)
retry("preserve/pause-refusal", preserve, "preserve_owner_refused", function(ctx)
    ctx.spy("Preserve", "pauseJob", false, "preserve_pause_waiting")
end)
retry("preserve/job-changed-during-pause", preserve, "preserve_owner_refused", function(ctx, job)
    ctx.spy("Preserve", "pauseJob", function()
        job.leaseUntil = job.leaseUntil + 1
        return true
    end)
end)
retry("floor/visual-pause-refusal", floor, "floor_owner_refused", function(ctx)
    ctx.spy("FloorSort", "pause", false, "floor_visual_release_pending")
end)
retry("storage/visual-pause-refusal", transfer, "storage_owner_refused", function(ctx)
    ctx.state.storageTransferVisual = { actor = ctx.actor, token = "pending-visual" }
    ctx.spy("NativeActions", "cancelVisualOwned", false, "storage_visual_release_pending")
end)

retry("trap/retry-reason-forces-terminal", trap, "trapper_knife_missing", nil, false)
retry("trap/cancel-refusal", trap, "trapper_knife_missing", function(ctx)
    ctx.spy("TrapperWork", "cancel", false, "trap_cancel_pending")
end, false)
retry("forage/cancel-refusal", forage, "forager_no_safe_route", function(ctx)
    ctx.spy("ForagerWork", "cancel", false, "forager_cancel_pending")
end, false)

retry("production/request-missing-tool", production, "missing_tool:ChopTree", function(ctx)
    ctx.spy("Dialogue", "missingToolKind", function(reason)
        assert(reason == "missing_tool:ChopTree", "missing tool reason")
        return "axe"
    end)
    ctx.spy("Dialogue", "requestMissingTool", function(actor, player, kind, snapshot, onSpoken, stillMissing)
        assert(actor == ctx.actor and player == ctx.player and kind == "axe" and stillMissing(), "missing tool request arguments")
        assert(snapshot == ctx.runtime.snapshot and type(onSpoken) == "function", "missing tool request snapshot and callback")
        return true
    end)
end)

for _, example in ipairs({
    { unload, "car_item_stored" }, { floor, "floor_item_stored" },
    { floor, "floor_item_discarded" }, { floor, "floor_item_pending" },
}) do
    F.case("retry/storage-progress/" .. example[2], function(ctx)
        local entry, reason = example[1], example[2]
        local job = assign(ctx, entry)
        job.fullAlertSpoken, job.haulScanChanges = true, 2
        ownerUpdate(ctx, entry, job, function() return true, reason end)
    end)
end
