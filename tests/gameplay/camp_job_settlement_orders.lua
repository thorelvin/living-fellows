-- SPDX-License-Identifier: MIT
local F = CampJobSettlement

F.case("barricade", "marked opening", { role = "maintainer", assigned = true, leased = true }, function(ctx)
    local door = ctx.object("Door")
    door.__class = "IsoDoor"
    local target = assert(ctx.life.describeObject(door, true))
    ctx.job.target = target
end)

F.case("build", "leased blueprint", { role = "builder", assigned = true, leased = true }, function(ctx)
    ctx.job.buildKind = "wall"
    ctx.job.target.face = 1
    ctx.afterRestore = function(restored)
        local actor = restored.actors[restored.worker]
        assert(restored.SC.BaseWork.abandonWorkerIdle(actor) and ISTimedActionQueue.queues[actor] == nil,
            "checking an idle worker must not allocate a timed action queue")
    end
end)

F.case("build", "player building", { role = "builder" }, function(ctx)
    ctx.job.buildKind = "wall"
    ctx.job.target.face = 1
    ctx.afterRestore = function(restored)
        assert(restored.life.takeOverBuild(restored.id))
    end
end)

F.case("craft_supply", "assigned supply", { role = "quartermaster", assigned = true, leased = true })

local function createdOrder(ctx, kind, okay, order)
    assert(okay, order)
    for _, job in ipairs(ctx.base.jobs) do
        if job.type == kind and job.target.orderId == order.id then
            ctx.id, ctx.job = job.id, job
            return
        end
    end
    error("The order did not create " .. kind .. " work.")
end

F.case("gather_materials", "running log order", { role = "woodcutter", leased = true }, function(ctx)
    table.remove(ctx.base.jobs, #ctx.base.jobs)
    local zone = ctx.zone("work")
    createdOrder(ctx, "gather_materials", ctx.life.createGatherOrder({
        material = "logs", zoneId = zone.id, destinationStorageId = ctx.storage("construction").id,
        requested = 2, workers = { ctx.worker },
    }))
end)

F.case("production", "running plank order", { role = "builder", leased = true }, function(ctx)
    table.remove(ctx.base.jobs, #ctx.base.jobs)
    createdOrder(ctx, "production", ctx.life.createProductionOrder({
        operation = "saw_planks", sourceStorageId = ctx.storage("construction").id,
        destinationStorageId = ctx.storage("output").id, requested = 2, workers = { ctx.worker },
    }))
end)
