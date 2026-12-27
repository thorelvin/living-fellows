-- SPDX-License-Identifier: MIT
-- Use BaseWork's terminal path with scripted owner outcomes and the real camp
-- scheduler. Each scenario resets the one job and its simulated world state.
SC_TEST_LOCAL_CAPTURES = { ["SCBaseWork.lua"] = "workerStages" }

function SC_TEST_RETRY_FIXTURE()
    local SC = LivingFellows
    local Life, Work, Jobs = SC.BaseLife, SC.BaseWork, SC.CampJobs
    local F = { life = Life, clock = 100000, worker = "retry-worker" }
    local scratch = assert(SC_TEST_CAPTURED_LOCALS.SCBaseWork)
    local function yes() return true end
    local function noop() end
    local function ownerResult() return false, F.reason, F.terminal end

    -- Skip pre-work tasks that have nothing to do with a terminal result.
    -- BaseWork itself dispatches the work result, computes the requested
    -- delay and invokes blockJob. Replacing the handlers leaves that entire
    -- path under test for both internal and delegated work.
    for _, stage in ipairs(scratch.workerStages) do stage.run = noop end
    scratch.workerStages[1].run = function(ctx) ctx.job = F.job end
    Work[Jobs.choreUpdate.method] = ownerResult
    for kind in pairs(Jobs.types) do
        local policy = Jobs.definition(kind)
        local dispatch = policy.update
        if dispatch then
            local module = dispatch.owner or policy.owner
            SC[module] = SC[module] or {}
            SC[module][dispatch.method] = ownerResult
        end
        local module = policy.owner
        if module and module ~= "BaseWork" then
            SC[module] = SC[module] or {}
            local owner = SC[module]
            for _, method in ipairs({ "cancel", "cancelJob", "pause", "pauseJob", "releaseAffinity",
                "cancelActor", "cancelUnstack", "releaseUnstackAffinity" }) do
                if not owner[method] then owner[method] = yes end
            end
        end
    end

    local square = { x = 100, y = 100, z = 0 }
    function square:getX() return self.x end
    function square:getY() return self.y end
    function square:getZ() return self.z end
    function square:isOutside() return false end
    function square:haveStains() return false end
    local actor = { id = F.worker, x = 100, y = 100, z = 0, __class = "IsoPlayer" }
    function actor:getX() return self.x end
    function actor:getY() return self.y end
    function actor:getZ() return self.z end
    function actor:getSquare() return square end
    actor.getCurrentSquare = actor.getSquare
    function actor:isDead() return false end
    local record = { actor = actor, id = F.worker, recruited = true }
    SC.Registry = {
        idOf = function(value) return value and value.id end,
        byId = function(id) if id == F.worker then return record end end,
        recordFor = function(value) if value == actor then return record end end,
    }
    function SC.GameplayUtil.gridSquare() return square end
    SC.Persistence = { restoreStatus = yes }
    SC.Commands = { cancelBaseJob = yes }
    SC.SortBatch = {
        update = ownerResult,
        savedForActor = noop,
        waitingForOwner = function(row) return row.target.retryTestBatchWaiting == true end,
    }
    SC.BandageWashing.needsReview = function(row)
        return row.type == "wash_dressings" and row.target.dressingReview == true
    end
    SC.Preserve.claimable = function(row) return row.target.phase ~= "review" end
    SC.CampCraft = { allows = yes }
    SC.LogYard.canClaim = yes
    local radio = assert(SC.RadioWork)
    local animalDelay = assert(SC.AnimalWork.retryDelay)
    SC.AnimalWork.retryDelay = function(job, reason)
        if F.captureAnimalReason then F.animalReason = reason end
        return animalDelay(job, reason)
    end

    Life.reset()
    local created, base = Life.create(square, "Retry camp")
    assert(created, tostring(base))
    assert(Life.assign(F.worker, "generalist", true))
    local animalDocument = assert(Life.animalDocument())
    local cleanDocument = assert(Life.export())

    function F.resetDocument()
        assert(Life.restore(cleanDocument))
        base, animalDocument = assert(Life.active()), assert(Life.animalDocument())
        F.clock = 100000
    end

    function F.prepare(kind, reason, attempts, options)
        SC_TEST_CLOCK = F.clock
        options = options or {}
        F.reason, F.terminal = reason, options.terminal ~= false
        F.captureAnimalReason, F.animalReason = options.captureAnimalReason, nil
        SC.Config._setForTests("baseJobBlockedRetryMs", options.blockedRetryMs)
        SC.RadioWork = options.radioAbsent ~= true and radio or nil
        local target = { x = 100, y = 100, z = 0, started = true }
        for key, value in pairs(options.target or {}) do target[key] = value end
        if kind == "preserve" then target.phase = target.phase or "load" end
        animalDocument.zones.retry = options.cooldown and {
            cooldowns = { drink = options.cooldown },
        } or nil

        local job = { id = "retry-job", type = kind, state = "reserved", priority = 4,
            reservedBy = F.worker, assignedId = F.worker, target = target,
            leaseUntil = SC_TEST_CLOCK + 45000, retryAt = 0, attempts = attempts,
            updatedAt = SC_TEST_CLOCK, createdAt = SC_TEST_CLOCK,
            haulScanChanges = options.haulScans, navigationRecovery = options.navigation }
        F.job = job
        base.jobs[1], base.jobs[2] = job, nil
        base.work.orders[1], base.production.orders[1] = nil, nil
        if kind == "gather_materials" or kind == "production" then
            target.orderId = "retry-order"
            local order = { id = target.orderId, operation = "chop_trees", material = "logs",
                state = "running", requested = 4, delivered = 0, completed = 0,
                workers = { F.worker }, createdAt = SC_TEST_CLOCK, updatedAt = SC_TEST_CLOCK }
            if kind == "gather_materials" then
                base.work.orders[1] = order
            else
                base.production.orders[1] = order
            end
        end
        return job
    end

    function F.block()
        Work.update(actor, actor, {})
        return F.job.state == "blocked"
    end

    function F.summary()
        for _, row in ipairs(Life.summary().rows) do
            if row.id == F.job.id then return row end
        end
        error("Expected job in the camp summary: " .. F.job.type)
    end

    function F.claimAt(clock)
        SC_TEST_CLOCK = clock
        local job = F.job
        local initialAttempts, initialRetry, initialUpdated = job.attempts, job.retryAt, job.updatedAt
        local offered = false
        -- Accept is the first caller hook after retry and ownership checks.
        -- Refusing there preserves the real claim predicate without making a lease.
        Life.claimJob(F.worker, function(candidate)
            if candidate == job then offered = true end
            return false
        end)
        job.attempts, job.retryAt, job.updatedAt = initialAttempts, initialRetry, initialUpdated
        return offered
    end

    function F.priorityAt(clock)
        SC_TEST_CLOCK = clock
        return Life.priorityWorkFor(F.worker) == F.job
    end

    function F.reclaim(clock)
        SC_TEST_CLOCK = clock
        return Life.claimJob(F.worker, function(candidate) return candidate == F.job end)
    end

    return F
end
