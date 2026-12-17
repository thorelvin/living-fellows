-- SPDX-License-Identifier: MIT
-- Real save, camp job and native-action wrapper coverage with fake world objects.
local F, SC = CampJobSettlement, LivingFellows
local Life, Heat, Chef, U = SC.BaseLife, SC.ChefHeat, SC.ChefWork, SC.GameplayUtil
local checks = 0

local function check(value, message)
    assert(value, message)
    checks = checks + 1
end

local function fixture(soleWorker)
    local ctx = F.new({ options = { role = "chef", soleWorker = soleWorker } })
    local function stove()
        local oven = ctx.object("Stove", "stove")
        oven.__class, oven.active, oven.toggles = "IsoStove", false, 0
        function oven:Activated() return self.active end
        function oven:isMicrowave() return false end
        return oven, assert(Life.describeObject(oven, true))
    end
    local oven, reference = stove()
    local other = stove()
    other.active = true
    local queued
    ctx.override(_G, "ISToggleStoveAction", { new = function(_, _, object)
        return {
            complete = function()
                object.toggles = object.toggles + 1
                object.active = not object.active
                return true
            end,
            stop = function() end,
        }
    end })
    ctx.override(_G, "ISTimedActionQueue", { add = function(action) queued = action end })
    ctx.override(U, "directInteractionAccess", function() return true, {} end)
    ctx.oven, ctx.reference, ctx.other = oven, reference, other
    ctx.queued = function() return queued end
    ctx.heatRecord = function() return Heat.ownedOven(Life.active(), reference.objectId) end
    ctx.reload = function()
        local data = assert(Life.export())
        Life.reset()
        assert(Life.restore(data))
        return assert(Life.active())
    end
    return ctx
end

local function mealJob(ctx)
    local okay, job = Life.enqueueJob({ type = "cook", assignedId = ctx.worker, target = { recipe = "Soup" } })
    assert(okay, job)
    assert(Life.claimJob(ctx.worker) == job)
    return job
end

local function jarJob(ctx)
    local source = ctx.storage("preservation_supplies")
    local okay, job = Life.enqueueJob({ type = "preserve", assignedId = ctx.worker, target = {
        method = "jar", phase = "heating", station = ctx.reference, recipe = "MakeJar",
        produceType = "Base.FishRoe", outputType = "Base.CannedRoe", verifiedOven = true,
        entries = { { id = "lf-item:roe", storageId = source.id, group = 4 } },
    } })
    assert(okay, job)
    assert(Life.claimJob(ctx.worker) == job)
    return job
end

local function switch(ctx, job)
    local actor = ctx.actors[ctx.worker]
    return Heat.ownedToggle(actor, ctx.oven, true, job, ctx.reference, nil, function()
        return Life.job(job.id) == job and job.reservedBy == U.idOf(actor)
    end)
end

local function retire(ctx)
    ctx.gone(ctx.worker)
    check(Life.forgetGoneResident(ctx.worker), "camp settles the dead cook")
end

local function cleanup(ctx, actorId)
    actorId = actorId or "generalist"
    local worker = ctx.actors[actorId]
    local okay, job = Chef.ensureFireCleanup(worker, Life.resident(actorId))
    assert(okay, job)
    check(job.target.ovenCleanup == ctx.reference.objectId and not job.assignedId,
        "schedule exact oven work any resident can claim")
    check(Life.claimJob(actorId, SC.CampJobs.heatCleanup) == job, "generalist can claim the cleanup")
    return worker, job
end

do
    local ctx = fixture(true)
    local job = mealJob(ctx)
    local action = assert(switch(ctx, job))
    check(not ctx.heatRecord() and not ctx.oven.active, "queuing heat does not claim or switch on the oven")
    check(action:complete(), "native switch completes")
    local record = ctx.heatRecord()
    check(record and record.jobId == job.id and record.kind == "cook", "verified heat records exact oven and job")
    check(not Chef.ensureFireCleanup(ctx.actors.generalist, Life.resident("generalist")),
        "live cook keeps the owned oven")
    retire(ctx)
    check(not Life.job(job.id) and ctx.heatRecord(), "oven ownership survives meal receipt deletion")
    ctx.reload()
    check(ctx.heatRecord() and ctx.heatRecord().jobId == job.id, "owned appliance survives cold reload")
    local abandoned, reason = Life.abandon()
    check(not abandoned and reason == "chef_oven_shutdown_pending", "abandonment keeps unresolved heat tracked")
    local worker, cleanupJob = cleanup(ctx)
    check(Chef.update(worker, {}, cleanupJob), "generalist queues a native off action")
    check(ctx.oven.active and ctx.oven.toggles == 1, "cleanup does not directly switch the oven")
    check(ctx.queued():complete(), "exact native shutdown completes after reload")
    local handled, _, _, done = Chef.update(worker, {}, cleanupJob)
    check(handled and done and not ctx.heatRecord() and not ctx.oven.active, "verify OFF before retiring heat record")
    check(ctx.other.active and ctx.other.toggles == 0, "pre-existing neighboring oven stays alone")
    check(Life.completeJob(cleanupJob.id, "generalist") and Life.abandon(), "camp can close after heat settlement")
    ctx.cleanup()
end

do
    local ctx = fixture(true)
    local job = mealJob(ctx)
    ctx.oven.active = true
    local action, reason = switch(ctx, job)
    check(not action and reason == "preserve_oven_already_set" and not ctx.heatRecord(),
        "a pre-lit oven never becomes a cooking-owned oven")
    ctx.oven.active = false
    action = assert(switch(ctx, job))
    ctx.oven.active = true
    check(not action:complete() and ctx.oven.toggles == 0 and not ctx.heatRecord(),
        "player activation between queue and completion is not claimed")
    ctx.cleanup()
end

do
    local ctx = fixture(true)
    local job = mealJob(ctx)
    check(assert(switch(ctx, job)):complete(), "set up a tracked oven")
    local grid = U.gridSquare
    local reference = ctx.reference
    local unavailable = true
    ctx.override(U, "gridSquare", function(x, y, z)
        if unavailable and x == reference.x and y == reference.y and z == reference.z then return nil end
        return grid(x, y, z)
    end)
    retire(ctx)
    ctx.reload()
    check(not Heat.ovenCleanupCandidate(Life.active(), {}) and ctx.heatRecord()
        and ctx.oven.toggles == 1, "unloaded oven waits without forgetting or changing heat")
    unavailable = false
    local ovenSquare = ctx.oven:getSquare()
    ovenSquare.objects = {}
    local replacement = ctx.object("Stove", "stove", ovenSquare)
    replacement.__class, replacement.active = "IsoStove", true
    function replacement:Activated() return self.active end
    check(not Heat.ovenCleanupCandidate(Life.active(), {}) and not ctx.heatRecord() and replacement.active,
        "a loaded replacement clears the old record without touching the replacement")
    ctx.cleanup()
end

do
    local ctx = fixture(false)
    local job = jarJob(ctx)
    check(assert(switch(ctx, job)):complete(), "set up an owned preservation oven")
    job.target.ovenOwned = true
    retire(ctx)
    check(not Heat.ovenCleanupCandidate(Life.active(), {}) and ctx.heatRecord(),
        "give the second Chef a short window to resume the batch")
    ctx.hour = ctx.hour + 4 / 60
    local worker, cleanupJob = cleanup(ctx)
    check(Chef.update(worker, {}, cleanupJob), "queue cleanup after no Chef took over")
    local continuing = Life.claimJob(ctx.successor, function(candidate) return candidate.id == job.id end)
    check(continuing == job, "replacement Chef can take charge before shutdown")
    check(not ctx.queued():complete() and ctx.oven.active and ctx.oven.toggles == 1,
        "native cleanup rechecks takeover before turning anything off")
    check(ctx.heatRecord() and ctx.heatRecord().jobId == job.id, "new chef keeps the existing record")
    ctx.cleanup()
end

SC_TEST_OWNED_OVEN_CHECKS = checks
