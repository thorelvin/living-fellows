-- SPDX-License-Identifier: MIT
-- Keep the scheduler, job leases, and worker state real. Script only the
-- environment and the feature owners at the boundaries of the worker loop.
local F = { cases = {} }
CampWorkerLoop = F
SC_TEST_LOCAL_CAPTURES = { ["SCBaseWork.lua"] = "states stateFor" }

function F.case(name, setup, action)
    F.cases[#F.cases + 1] = { name = name, setup = setup, action = action or "update" }
end

function F.keys(values)
    local result = {}
    for key in pairs(values) do result[#result + 1] = key end
    table.sort(result)
    return result
end

local function actorAt(id, square)
    local actor = { id = id, __class = "IsoPlayer", square = square, data = { SC_Id = id } }
    local inventory = {}
    function inventory:getItems() return {} end
    function actor:getSquare() return self.square end
    actor.getCurrentSquare = actor.getSquare
    function actor:getX() return self.square.x + 0.5 end
    function actor:getY() return self.square.y + 0.5 end
    function actor:getZ() return self.square.z end
    function actor:getInventory() return inventory end
    function actor:getModData() return self.data end
    function actor:isDead() return false end
    function actor:getVehicle() return nil end
    function actor:getCharacterActions() return {} end
    return actor
end

local function pack(...)
    return { n = select("#", ...), ... }
end
F.pack = pack

local defaults = {
    Commands = { pendingBaseOrder = false },
    Downtime = { parkingExitCamp = false, canPerform = false, update = false, cancel = true },
    Production = { releaseDrag = true, cancelActor = true, pauseJob = true, update = false },
    ChefWork = { ensureFireCleanup = false, ensureAutomaticJob = false, mustTendHeat = false,
        cancelActor = true, pauseJob = true, update = false },
    Preserve = { ensureAutomaticJob = false, mustTendHeat = false, cancelActor = true,
        pauseJob = true, update = false },
    ForagerWork = { ensureAutomaticJob = false, cancel = true, update = false },
    TrapperWork = { ensureAutomaticJob = false, cancel = true, update = false },
    TrapCraftWork = { ensureAutomaticJob = false, ensureCampJob = false, isRecipe = true,
        cancel = true, update = false },
    CampCraft = { allows = true, cancel = true, update = false },
    AnimalWork = { doorJob = false, nightClosingJob = false },
    FishingNets = { needsRecovery = false, update = false, cancel = true },
    Fishing = { active = false, update = false, cancel = true },
    Encounter = { cancelScavenge = true },
    FloorSort = { pause = true, pauseJob = true, cancelActor = true, cancel = true, update = false },
    SortBatch = { update = false, restoreState = true, returnCargo = true },
    MedicalVisits = { cancelActor = true, cancel = true, update = false },
    Medical = { update = false },
    BandageWashing = { cancelActor = true, cancel = true, pauseJob = true, update = false },
    LogYard = { cancelActorUnstack = true, cancelUnstack = true, cancel = true,
        pauseJob = true, update = false },
    RadioWork = { pause = true, cancelActor = true, pauseJob = true, update = false },
    GatherWork = { cancelActor = true, pauseJob = true, update = false },
    FarmWork = { cancelActor = true, cancel = true, pauseJob = true, update = false },
    WorkTransport = { retainBaseCargo = true },
    Navigation = { cancel = true, request = true, isActive = false },
    Dialogue = { requestMissingTool = true },
    BaseWatch = { isLeader = false },
    NativeActions = { isWorkActive = false },
    BaseFuel = { cancel = true, pauseJob = true, update = false },
    GeneratorRefuel = { cancel = true, pauseJob = true, update = false },
    VehicleRefuel = { cancel = true, pauseJob = true, update = false },
    VehicleUnload = { cancel = true, pauseJob = true, update = false },
    VehicleUpkeep = { cancel = true, pauseJob = true, update = false },
    GeneratorServices = { cancel = true, pauseJob = true, update = false },
}

function F.new()
    local SC = LivingFellows
    local life = SC.BaseLife
    local captured = SC_TEST_CAPTURED_LOCALS.SCBaseWork
    local ctx = { SC = SC, life = life, id = "worker", trace = {}, jobs = {}, runtime = {},
        cancelReason = "hazard_pause", clock = 100000, hour = 24 }
    local overrides, squares, records = {}, {}, {}
    function ctx.override(owner, key, value)
        overrides[#overrides + 1] = { owner, key, owner[key] }
        owner[key] = value
    end
    function ctx.cleanup()
        for i = #overrides, 1, -1 do
            local entry = overrides[i]
            entry[1][entry[2]] = entry[3]
        end
    end
    function ctx.note(value)
        if ctx.running then ctx.trace[#ctx.trace + 1] = value end
    end
    function ctx.spy(module, name, ...)
        if not SC[module] then ctx.override(SC, module, {}) end
        local values = pack(...)
        ctx.override(SC[module], name, function(...)
            ctx.note(module .. "." .. name .. "/" .. select("#", ...))
            if type(values[1]) == "function" then return values[1](...) end
            return SC.Call.unpack(values)
        end)
    end
    function ctx.predicate(name, ...)
        ctx.spy("BaseLife", name, ...)
    end
    function ctx.dropModule(module) ctx.override(SC, module, nil) end
    function ctx.clearState() captured.states[ctx.actor] = nil end
    function ctx.currentState() return captured.states[ctx.actor] end
    function ctx.square(x, y, z)
        x, y, z = x or 100, y or 100, z or 0
        local key = x .. ":" .. y .. ":" .. z
        if squares[key] then return squares[key] end
        local square = { x = x, y = y, z = z, objects = {} }
        function square:getX() return self.x end
        function square:getY() return self.y end
        function square:getZ() return self.z end
        function square:getObjects() return self.objects end
        function square:getSpecialObjects() return self.objects end
        function square:getWorldObjects() return {} end
        function square:isFree() return true end
        function square:isOutside() return self.outside == true end
        function square:isBlockedTo() return false end
        function square:haveStains() return false end
        squares[key] = square
        return square
    end
    ctx.actor = actorAt(ctx.id, ctx.square())
    ctx.player = actorAt("player", ctx.square())
    local other = actorAt("other", ctx.square())
    records.worker = { actor = ctx.actor, id = ctx.id, recruited = true }
    records.other = { actor = other, id = other.id, recruited = true }
    ctx.override(SC, "Registry", {
        byId = function(id) return records[id] end,
        idOf = function(actor) return actor and actor.id end,
        idByActor = function(actor) return actor and actor.id end,
        recordFor = function(actor) return actor and records[actor.id] end,
        living = function() return { ctx.actor, other } end,
    })
    ctx.override(SC, "Persistence", { restoreStatus = function() return true end })
    ctx.override(SC.GameplayUtil, "gridSquare", function(x, y, z)
        return squares[x .. ":" .. y .. ":" .. z]
    end)
    ctx.override(_G, "getGameTime", function()
        return { getWorldAgeHours = function() return ctx.hour end, getHour = function() return 12 end }
    end)
    ctx.override(_G, "getPlayer", function() return ctx.player end)
    ctx.override(_G, "getSpecificPlayer", function() return ctx.player end)
    ctx.override(_G, "SC_TEST_CLOCK", ctx.clock)

    life.reset()
    local established, base = life.create(ctx.square(), "Worker loop")
    assert(established, tostring(base))
    ctx.base = base
    base.settings.routines = false
    ctx.state = captured.stateFor(ctx.actor)
    function ctx.configureRole(role, duty)
        if duty == nil then duty = true end
        local assigned, result = life.assign(ctx.id, role, duty)
        assert(assigned, tostring(result))
        return result
    end
    ctx.configureRole("generalist")
    assert(life.assign("other", "generalist", true))

    for module, methods in pairs(defaults) do
        for name, value in pairs(methods) do ctx.spy(module, name, value) end
    end
    ctx.spy("BandageWashing", "needsReview", false)
    ctx.spy("AnimalWork", "retryDelay", nil)
    ctx.spy("Commands", "export", nil)
    ctx.spy("Downtime", "peek", nil)
    ctx.spy("SortBatch", "savedForActor", nil)
    ctx.spy("Dialogue", "missingToolKind", nil)
    ctx.spy("GameplayUtil", "characterStatValue", 0)
    ctx.spy("GameplayUtil", "stop", true)
    for _, owner in ipairs({ "ChefWork", "Preserve", "FarmWork" }) do
        ctx.spy(owner, "cancelJob", true)
    end
    for _, owner in ipairs({ "LogYard", "VehicleUnload", "VehicleRefuel", "GeneratorRefuel",
        "VehicleUpkeep", "GeneratorServices" }) do
        ctx.spy(owner, "releaseAffinity", true)
    end
    for name, value in pairs({ workPermitted = true, outdoorNightRestricted = false,
        isInside = true, withinWorkReach = true, jobAllowsWorkReach = true,
        atStorageAccess = false, isOutdoorSquare = false, foragerAvailable = true,
        guardStatus = false, outdoorJob = false }) do
        ctx.predicate(name, value)
    end
    ctx.predicate("restriction", nil)
    ctx.predicate("zoneCenter", nil)

    -- Trace calls to the real job API. Setup calls and nested changes still
    -- use the same code, while the golden names the operations during a beat.
    for _, name in ipairs({ "claimJob", "releaseJob", "blockJob", "completeJob", "touchJob", "cancelJob", "jobFor", "noteJobStorageProgress" }) do
        ctx.spy("BaseLife", name, life[name])
    end

    function ctx.job(kind, options)
        options = options or {}
        local assignedId = options.assigned == true and ctx.id or options.assigned
        if assignedId == false then assignedId = nil end
        local target = options.target or { x = 100, y = 100, z = 0 }
        -- Use the real enqueue API for ordinary jobs. Specialized producers
        -- have their own validation. Seed an already-saved row for those so
        -- the scenario can exercise the worker with the exact checkpoint.
        local snapshot = options.snapshot or kind == "trap" or kind == "trap_supply"
            or kind == "camp_craft" or kind == "forage" or kind == "preserve"
            or kind == "haul" or kind == "maintain"
        local enqueued, job = life.enqueueJob({
            type = snapshot and "repair" or kind,
            target = { x = target.x or 100, y = target.y or 100, z = target.z or 0 },
            assignedId = assignedId, recipeId = options.recipeId, priority = options.priority,
        })
        assert(enqueued, kind .. " enqueue failed: " .. tostring(job))
        job.type, job.target = kind, target
        job.assignedId, job.recipeId = assignedId, options.recipeId
        if options.blocker then job.blocker = options.blocker end
        if options.lease or options.active then
            local holder = type(options.lease) == "string" and options.lease or ctx.id
            job.state, job.reservedBy, job.leaseUntil = "reserved", holder, SC_TEST_CLOCK + 60000
            if options.active then
                assert(life.touchJob(job.id, holder, "active"), "touch fixture lease")
            end
            if holder == ctx.id then ctx.state.jobId = job.id end
        end
        ctx.jobs[#ctx.jobs + 1] = job
        return job
    end
    return ctx
end
