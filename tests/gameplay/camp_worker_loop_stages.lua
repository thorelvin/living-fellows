-- SPDX-License-Identifier: MIT

local F = CampWorkerLoop

local function pair(name, setup)
    F.case("stage/" .. name .. "/off", function(ctx) setup(ctx, false) end)
    F.case("stage/" .. name .. "/on", function(ctx) setup(ctx, true) end)
end

local function peek(ctx, kind)
    ctx.spy("Downtime", "peek", { active = { kind = kind } })
end

local function bed(ctx, fatigue, available, reason)
    ctx.spy("GameplayUtil", "characterStatValue", fatigue)
    ctx.spy("Downtime", "canPerform", available, reason)
    ctx.spy("Downtime", "update", function(_, _, _, desired)
        if desired == "rest_bed" then return true, "rest_bed_active" end
        return true, "repair_active"
    end)
end

local function repair(ctx, lease, assigned)
    return ctx.job("repair", { lease = lease, active = lease, assigned = assigned })
end

local function repairUpdate(ctx)
    ctx.spy("Downtime", "update", true, "repair_active")
end

local function shelter(ctx)
    ctx.spy("BaseWork", "approachCampShelter", true, "shelter_route")
end

local function outdoorActor(ctx)
    ctx.predicate("isOutdoorSquare", function(value) return value == ctx.actor end)
end

local function workingOutdoors(ctx)
    ctx.predicate("isOutdoorSquare", true)
end

local function forage(ctx, store, lease)
    local target = { x = ctx.base.core.x, y = ctx.base.core.y, z = ctx.base.core.z, store = store }
    return ctx.job("forage", { target = target, assigned = true, lease = lease, active = lease })
end

local function door(ctx)
    local target = {
        x = ctx.base.core.x, y = ctx.base.core.y, z = ctx.base.core.z,
        animal = true, operation = "animal_open",
    }
    ctx.spy("AnimalWork", "doorJob", function(job)
        return job.type == "farm" and job.target.animal == true and job.target.operation == "animal_open"
    end)
    ctx.spy("FarmWork", "jobModifier", 0, true)
    ctx.spy("FarmWork", "cancelJob", true)
    ctx.spy("FarmWork", "update", true, "animal_door_active")
    return ctx.job("farm", { target = target })
end

local function ownedHeat(ctx, pending)
    ctx.base.chefOwnedHeat = { workerId = "former_chef" }
    ctx.spy("ChefWork", "ensureFireCleanup", pending)
    if pending then
        ctx.spy("ChefWork", "cancelJob", true)
        ctx.spy("ChefWork", "update", true, "heat_cleanup_active")
        return ctx.job("cook", { target = { outdoorCleanup = true } })
    end
end

pair("pending_base_order", function(ctx, enabled)
    ctx.spy("Commands", "pendingBaseOrder", enabled)
end)

pair("off_duty", function(ctx, enabled)
    ctx.configureRole("generalist", not enabled)
    ctx.spy("Navigation", "peek", { goalAction = "base_guard_patrol" })
end)

pair("parking_exit", function(ctx, enabled)
    ctx.configureRole("generalist", false)
    ctx.spy("Downtime", "parkingExitCamp", enabled)
    ctx.spy("Downtime", "update", true, "camp_parking_exit")
end)

pair("missing_camp", function(ctx, enabled)
    if enabled then ctx.predicate("active", nil) end
end)

pair("active_rest", function(ctx, enabled)
    if enabled then peek(ctx, "rest_bed") end
    ctx.spy("Downtime", "update", true, "rest_bed_active")
end)

pair("blocked_tool_report", function(ctx, enabled)
    local job = ctx.job("repair", { blocker = "tool_missing" })
    job.state, job.retryAt = "blocked", SC_TEST_CLOCK + 30000
    if enabled then
        ctx.state.pendingToolRequest = {
            jobId = job.id, kind = "hammer", reason = job.blocker, createdAt = SC_TEST_CLOCK,
        }
    end
    ctx.spy("Dialogue", "requestMissingTool", true)
end)

pair("held_job", function(ctx, enabled)
    if enabled then repair(ctx, true) end
    repairUpdate(ctx)
end)

pair("held_owner", function(ctx, enabled)
    ctx.job("sort_floor", { lease = true, active = true })
    if enabled then ctx.dropModule("FloorSort")
    else ctx.spy("FloorSort", "update", true, "floor_sort_active") end
end)

pair("restriction", function(ctx, enabled)
    ctx.predicate("restriction", enabled and "quarantine" or nil)
    ctx.predicate("workPermitted", not enabled)
    repair(ctx, true)
    repairUpdate(ctx)
    ctx.spy("BaseWork", "cancel", true)
end)

pair("watch_restriction", function(ctx, enabled)
    ctx.predicate("restriction", "watch")
    repair(ctx, true)
    ctx.predicate("outdoorJob", enabled)
    ctx.predicate("workPermitted", not enabled)
    repairUpdate(ctx)
    ctx.spy("BaseWork", "cancel", true)
end)

pair("orphaned_corpse_drag", function(ctx, enabled)
    if not enabled then
        ctx.job("production", { lease = true, active = true })
        ctx.spy("Production", "update", true, "production_active")
    end
    ctx.spy("Production", "releaseDrag", true)
end)

pair("base_watch_shelter", function(ctx, enabled)
    ctx.spy("BaseWatch", "isLeader", enabled)
    workingOutdoors(ctx)
    ctx.predicate("outdoorJob", true)
    ctx.spy("Fishing", "active", true)
    repair(ctx, true)
    repairUpdate(ctx)
    ctx.spy("BaseWork", "cancel", true)
    shelter(ctx)
end)

pair("animal_door_safety", function(ctx, enabled)
    if enabled then ctx.configureRole("farmer", true) end
    door(ctx)
end)

pair("owned_heat", function(ctx, enabled)
    if enabled then ownedHeat(ctx, true) end
end)

pair("queued_heat_cleanup", function(ctx, enabled)
    ownedHeat(ctx, enabled)
end)

pair("forager_reach", function(ctx, enabled)
    ctx.configureRole("forager", true)
    forage(ctx, false, true)
    ctx.predicate("jobAllowsWorkReach", not enabled)
    ctx.spy("ForagerWork", "update", true, "forage_active")
    ctx.spy("BaseWork", "cancelJob", true)
end)

pair("forager_night", function(ctx, enabled)
    ctx.configureRole("forager", true)
    forage(ctx, false, true)
    ctx.predicate("jobAllowsWorkReach", true)
    ctx.predicate("outdoorNightRestricted", enabled)
    ctx.spy("ForagerWork", "update", true, "forage_active")
    ctx.spy("BaseWork", "cancelJob", true)
end)

pair("outdoor_night", function(ctx, enabled)
    ctx.predicate("outdoorNightRestricted", enabled)
    workingOutdoors(ctx)
    ctx.predicate("outdoorJob", true)
    ctx.spy("Fishing", "active", true)
    repair(ctx, true)
    repairUpdate(ctx)
    ctx.spy("BaseWork", "cancel", true)
    shelter(ctx)
end)

pair("fishing_nets", function(ctx, enabled)
    ctx.spy("FishingNets", "needsRecovery", enabled)
    ctx.spy("FishingNets", "update", true, "fishing_nets_recovering")
end)

pair("angler", function(ctx, enabled)
    if enabled then ctx.configureRole("angler", true) end
    ctx.spy("Fishing", "update", true, "fishing_active")
end)

pair("fishing_paused", function(ctx, enabled)
    ctx.spy("Fishing", "active", enabled)
end)

pair("outside_camp", function(ctx, enabled)
    ctx.predicate("isInside", not enabled)
    ctx.predicate("withinWorkReach", false)
    ctx.spy("GameplayUtil", "loadedSquare", { x = ctx.base.core.x, y = ctx.base.core.y, z = 0 })
    ctx.spy("Navigation", "request", true, "return_to_rally")
end)

pair("outside_work_reach", function(ctx, enabled)
    ctx.predicate("isInside", false)
    ctx.predicate("withinWorkReach", enabled)
    ctx.predicate("jobAllowsWorkReach", true)
    repair(ctx, false)
    repairUpdate(ctx)
    ctx.spy("GameplayUtil", "loadedSquare", { x = ctx.base.core.x, y = ctx.base.core.y, z = 0 })
    ctx.spy("Navigation", "request", true, "return_to_rally")
end)

pair("outside_storage_access", function(ctx, enabled)
    ctx.predicate("isInside", false)
    ctx.predicate("withinWorkReach", true)
    ctx.predicate("jobAllowsWorkReach", false)
    ctx.predicate("atStorageAccess", enabled)
    repair(ctx, true)
    repairUpdate(ctx)
    ctx.spy("GameplayUtil", "loadedSquare", { x = ctx.base.core.x, y = ctx.base.core.y, z = 0 })
    ctx.spy("Navigation", "request", true, "return_to_rally")
end)

pair("emergency_fatigue", function(ctx, enabled)
    repair(ctx, true)
    bed(ctx, enabled and 0.9 or 0.6, true, "bed_found")
    ctx.spy("BaseWork", "cancel", true)
end)

pair("sleep_before_new_job", function(ctx, enabled)
    repair(ctx, false)
    bed(ctx, enabled and 0.6 or 0, true, "bed_found")
end)

pair("guard_shift", function(ctx, enabled)
    ctx.configureRole("guard", true)
    ctx.predicate("guardStatus", enabled)
    ctx.predicate("zoneCenter", nil)
    ctx.spy("Navigation", "peek", { goalAction = "base_guard_patrol" })
end)

pair("active_quiet_activity", function(ctx, enabled)
    if enabled then peek(ctx, "window_watch") end
    ctx.spy("Downtime", "update", true, "window_watch_active")
end)

pair("quiet_activity_cancel", function(ctx, enabled)
    if enabled then repair(ctx, true) end
    peek(ctx, "window_watch")
    repairUpdate(ctx)
end)

pair("leader_check_in", function(ctx, enabled)
    ctx.base.settings.routines = true
    ctx.spy("BaseWatch", "isLeader", enabled)
    ctx.spy("Downtime", "canPerform", true)
    ctx.spy("Downtime", "update", function(_, _, _, desired)
        if desired == "leader_check_in" then return true, "leader_check_in" end
        return false, "idle"
    end)
end)

pair("chef_planner", function(ctx, enabled)
    if enabled then ctx.configureRole("chef", true) end
    ctx.spy("ChefWork", "ensureAutomaticJob", false)
end)

pair("preserve_planner", function(ctx, enabled)
    ctx.configureRole("chef", true)
    ctx.spy("ChefWork", "ensureAutomaticJob", not enabled)
end)

pair("trapper_planner", function(ctx, enabled)
    if enabled then ctx.configureRole("trapper", true) end
end)

pair("forager_planner", function(ctx, enabled)
    if enabled then ctx.configureRole("forager", true) end
end)

pair("trapper_craft_planner", function(ctx, enabled)
    ctx.configureRole("trapper", true)
    ctx.predicate("restriction", not enabled and "watch" or nil)
end)

pair("camp_craft_planner", function(ctx, enabled)
    ctx.predicate("restriction", not enabled and "watch" or nil)
end)

pair("quiet_pause_due", function(ctx, enabled)
    ctx.base.settings.routines = true
    ctx.state.nextQuietAt = enabled and SC_TEST_CLOCK or (SC_TEST_CLOCK + 1000)
    ctx.spy("Downtime", "canPerform", true)
    ctx.spy("Downtime", "update", function(_, _, _, desired)
        if desired == "window_watch" then return true, "window_watch_active" end
        return false, "idle"
    end)
end)

pair("quiet_pause_lookout_cadence", function(ctx, enabled)
    ctx.base.settings.routines = true
    ctx.state.nextQuietAt = SC_TEST_CLOCK
    ctx.state.quietPasses = enabled and 3 or 2
    ctx.spy("Downtime", "canPerform", true)
    ctx.spy("Downtime", "update", true, "quiet_pause_active")
end)

pair("new_claim", function(ctx, enabled)
    if enabled then repair(ctx, false) end
    repairUpdate(ctx)
end)

pair("guard_named_claim", function(ctx, enabled)
    ctx.configureRole("guard", true)
    ctx.predicate("guardStatus", true)
    ctx.predicate("zoneCenter", nil)
    repair(ctx, false, enabled)
    repairUpdate(ctx)
end)

pair("claim_owner", function(ctx, enabled)
    ctx.job("sort_floor")
    if enabled then ctx.override(ctx.SC.FloorSort, "update", nil)
    else ctx.spy("FloorSort", "update", true, "floor_sort_active") end
end)

-- Exercise admission through the real scheduler, then restore the owner.
do
    local ctx = F.new()
    local floor = ctx.job("sort_floor", { priority = 5 })
    local owner = ctx.SC.FloorSort
    ctx.dropModule("FloorSort")
    assert(ctx.life.claimJob(ctx.id) == nil and floor.state == "pending",
        "missing Floor Sort owner must leave its job queued")

    ctx.override(owner, "update", nil)
    ctx.override(ctx.SC, "FloorSort", owner)
    local alternative = repair(ctx, false)
    assert(ctx.life.claimJob(ctx.id) == alternative and floor.state == "pending" and floor.reservedBy == nil,
        "Floor Sort without update must leave the floor queued and admit other work")

    ctx.spy("FloorSort", "update", true, "floor_sort_active")
    assert(ctx.life.claimJob("other") == floor and floor.reservedBy == "other",
        "restored Floor Sort update must make the queued job claimable")

    local cargo = { ownerId = "other" }
    floor.target.floorCargo = cargo
    local lease = floor.leaseUntil
    ctx.override(owner, "update", nil)
    assert(ctx.life.claimJob("other") == floor and floor.leaseUntil == lease and floor.target.floorCargo == cargo,
        "Floor Sort without update must preserve an existing lease and exact cargo")
    ctx.cleanup()
end

pair("idle_downtime", function(ctx, enabled)
    ctx.base.settings.routines = enabled
    ctx.spy("Downtime", "update", false, "idle")
end)

pair("scavenge_handoff", function(ctx, enabled)
    repair(ctx, true)
    repairUpdate(ctx)
    ctx.spy("Encounter", "cancelScavenge", not enabled, enabled and "loot_pose_owned" or nil)
end)

pair("changed_job_storage_visual", function(ctx, enabled)
    local job = repair(ctx, true)
    ctx.state.jobId = enabled and "old_job" or job.id
    ctx.state.storageTransferVisual = { actor = ctx.actor, token = "storage_pose" }
    ctx.state.phase, ctx.state.floorCandidate, ctx.state.cargo = "working", {}, {}
    repairUpdate(ctx)
    ctx.spy("NativeActions", "cancelVisualOwned", true)
end)

pair("changed_job_floor_pose", function(ctx, enabled)
    repair(ctx, true)
    ctx.state.jobId = "old_job"
    ctx.state.phase, ctx.state.floorCandidate, ctx.state.cargo = "working", {}, {}
    ctx.spy("FloorSort", "pause", not enabled, enabled and "floor_visual_release_pending" or nil)
    repairUpdate(ctx)
end)

F.case("interaction/farmer_door_before_owned_heat", function(ctx)
    ctx.configureRole("farmer", true)
    door(ctx)
    ownedHeat(ctx, true)
end)

F.case("interaction/sleep_before_guard_status", function(ctx)
    ctx.configureRole("guard", true)
    ctx.predicate("guardStatus", true)
    repair(ctx, false, true)
    bed(ctx, 0.6, true, "bed_found")
end)

F.case("interaction/trapper_crafts_without_outdoor_planning_at_night", function(ctx)
    ctx.configureRole("trapper", true)
    ctx.predicate("outdoorNightRestricted", true)
end)

F.case("interaction/night_held_farm", function(ctx)
    ctx.configureRole("farmer", true)
    ctx.predicate("outdoorNightRestricted", true)
    workingOutdoors(ctx)
    ctx.job("farm", { lease = true, active = true })
    ctx.spy("FarmWork", "update", true, "farm_active")
    shelter(ctx)
end)

F.case("interaction/night_chef_tending_heat", function(ctx)
    ctx.configureRole("chef", true)
    ctx.predicate("outdoorNightRestricted", true)
    outdoorActor(ctx)
    ctx.job("cook", { lease = true, active = true })
    ctx.spy("ChefWork", "mustTendHeat", true)
    ctx.spy("ChefWork", "update", true, "chef_tending_heat")
    shelter(ctx)
end)

F.case("interaction/night_preserve_tending_heat", function(ctx)
    ctx.configureRole("chef", true)
    ctx.predicate("outdoorNightRestricted", true)
    outdoorActor(ctx)
    ctx.job("preserve", { lease = true, active = true, target = {
        method = "jar", phase = "heating", station = {
            x = ctx.base.core.x, y = ctx.base.core.y, z = ctx.base.core.z, objectIndex = 0, objectId = "object:1",
        },
        entries = { { id = "lf-item:1", storageId = "storage:1", group = 1 } },
        recipe = "Base.CannedTomatoes", outputType = "Base.CannedTomato", produceType = "Base.Tomato",
        ovenOwned = true,
    } })
    ctx.spy("Preserve", "mustTendHeat", true)
    ctx.spy("Preserve", "update", true, "preserve_tending_heat")
    shelter(ctx)
end)

F.case("interaction/angler_sleeps_before_fishing", function(ctx)
    ctx.configureRole("angler", true)
    bed(ctx, 0.6, true, "bed_found")
    ctx.spy("Fishing", "active", true)
    ctx.spy("Fishing", "update", true, "fishing_active")
end)

F.case("interaction/net_owner_sleeps_before_recovery", function(ctx)
    bed(ctx, 0.6, true, "bed_found")
    ctx.spy("FishingNets", "needsRecovery", true)
    ctx.spy("FishingNets", "update", true, "fishing_nets_recovering")
end)

F.case("interaction/night_forage_put_away", function(ctx)
    ctx.configureRole("forager", true)
    ctx.predicate("outdoorNightRestricted", true)
    ctx.predicate("jobAllowsWorkReach", true)
    outdoorActor(ctx)
    ctx.spy("ForagerWork", "ensureAutomaticJob", function(_, _, putAwayOnly)
        if putAwayOnly == true then forage(ctx, true, false) end
    end)
    ctx.spy("ForagerWork", "update", true, "forage_putting_away")
    shelter(ctx)
end)

for _, reason in ipairs({ "bed_found", "bed_searching", "bed_missing" }) do
    F.case("interaction/exhausted_with_job/" .. reason, function(ctx)
        repair(ctx, true)
        bed(ctx, 0.9, reason == "bed_found", reason)
        ctx.spy("BaseWork", "cancel", true)
    end)
end

F.case("interaction/quiet_clean_with_clean_job", function(ctx)
    ctx.job("clean", { lease = true, active = true })
    peek(ctx, "clean_base")
    ctx.spy("Downtime", "update", true, "cleaning_finishing")
end)

for _, reason in ipairs({
    "fishing_zone_missing", "fishing_rod_missing", "fishing_bait_missing",
    "fishing_engine_cooldown", "no_fishing_water", "fishing_route_pending",
}) do
    F.case("interaction/angler/" .. reason, function(ctx)
        ctx.configureRole("angler", true)
        repair(ctx, false)
        ctx.spy("Fishing", "update", false, reason)
        repairUpdate(ctx)
    end)
end

local roles = {}
for role in pairs(LivingFellows.BaseLife.ROLES) do roles[#roles + 1] = role end
table.sort(roles)

for _, role in ipairs(roles) do
    for _, night in ipairs({ false, true }) do
        for _, held in ipairs({ "none", "outdoor", "indoor" }) do
            for _, restriction in ipairs({ "none", "watch" }) do
                for _, onShift in ipairs({ false, true }) do
                    local name = table.concat({
                        "grid", role, night and "night" or "day", held, restriction, onShift and "guard" or "offshift",
                    }, "/")
                    F.case(name, function(ctx)
                        ctx.configureRole(role, true)
                        ctx.predicate("outdoorNightRestricted", night)
                        ctx.predicate("restriction", restriction == "watch" and "watch" or nil)
                        ctx.predicate("workPermitted", restriction ~= "watch" or held ~= "outdoor")
                        ctx.predicate("foragerAvailable", restriction ~= "watch")
                        ctx.predicate("guardStatus", onShift)
                        ctx.predicate("zoneCenter", nil)
                        ctx.predicate("outdoorJob", held == "outdoor")
                        if held ~= "none" then repair(ctx, true) end
                        ctx.spy("BaseWork", "cancel", true)
                        repairUpdate(ctx)
                    end)
                end
            end
        end
    end
end
