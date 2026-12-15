-- SPDX-License-Identifier: MIT
-- Loaded only by the copied-save combat CPU probe.
local Counters = {}
local decision, rows, visual, visuals
local nilKey = {}

local function mark(keys, ...)
    local count = select("#", ...)
    local last = keys
    for index = 1, count - 1 do
        local key = select(index, ...)
        if key == nil then key = nilKey end
        last[key] = last[key] or {}
        last = last[key]
    end
    local key = select(count, ...)
    if key == nil then key = nilKey end
    if last[key] then return 0 end
    last[key] = true
    return 1
end

function Counters.edge(actor, from, to, options)
    if not decision then return end
    options = type(options) == "table" and options or {}
    local bash = options.allowDoorBash == true
    decision.classifications = decision.classifications + 1
    decision.uniqueEdges = decision.uniqueEdges + mark(decision.edges, actor, from, to,
        options.allowHazards == true, options.ignoreSafehouse == true, options.forbiddenWindow,
        options.snapshot, bash, bash and options.doorBashTool, bash and options.doorBashTargetRoom)
end

function Counters.openedBatch(batch)
    if decision then decision.batches = decision.batches + mark(decision.opened, batch) end
end

function Counters.closedBatch(batch)
    if not decision then return end
    if batch.count >= 2048 then
        decision.capped = decision.capped + mark(decision.saturated, batch)
    end
    decision.largestBatch = math.max(decision.largestBatch, batch.count)
end

function Counters.beginVisual()
    if visuals then visual = { barriers = 0, unique = 0, strikes = 0, protected = 0, edges = {} } end
end

function Counters.barrier(from, to)
    if not visual then return end
    visual.barriers = visual.barriers + 1
    visual.unique = visual.unique + mark(visual.edges, from, to)
end

function Counters.strike()
    if visual then visual.strikes = visual.strikes + 1 end
end

function Counters.protectedEdge()
    if visual then visual.protected = visual.protected + 1 end
end

function Counters.endVisual(checks, deferred)
    if not visual then return end
    visuals[#visuals + 1] = string.format("%d,%d,%d,%d,%d,%d",
        checks, deferred, visual.strikes, visual.protected, visual.barriers, visual.unique)
    visual = nil
end

function Counters.install(SC)
    local update = SC.Combat.update
    local openSegment = SC.Navigation.openSegment
    local context = SC.MeleeKiting.context
    SC.Combat.update = function(...)
        if not rows or decision then return update(...) end
        local active = {
            segments = 0, classifications = 0, uniqueEdges = 0, batches = 0,
            capped = 0, largestBatch = 0, kitingCalls = 0, uniqueKiting = 0,
            distinctInputs = 0, opened = {}, saturated = {}, edges = {}, kiting = {}, kitingInputs = {},
        }
        decision = active
        local result = SC.Call.pack(pcall(update, ...))
        decision = nil
        rows[#rows + 1] = string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d",
            #rows + 1, active.segments, active.classifications, active.uniqueEdges, active.batches,
            active.capped, active.largestBatch, active.kitingCalls, active.uniqueKiting, active.distinctInputs)
        if not result[1] then error(result[2], 0) end
        return SC.Call.unpack(result, 2, result.n)
    end
    SC.Navigation.openSegment = function(...)
        if decision then decision.segments = decision.segments + 1 end
        return openSegment(...)
    end
    SC.MeleeKiting.context = function(actor, snapshot, target, weapon, readiness)
        if decision then
            local targetActor = target and target.actor
            local item = weapon and weapon.item
            decision.kitingCalls = decision.kitingCalls + 1
            decision.uniqueKiting = decision.uniqueKiting
                + mark(decision.kiting, actor, targetActor, item, snapshot)
            decision.distinctInputs = decision.distinctInputs + mark(decision.kitingInputs,
                actor, targetActor, item, snapshot, readiness.indoors, readiness.support,
                readiness.health, readiness.woundPressure, readiness.pain, readiness.staminaCritical,
                readiness.endurance, readiness.enduranceReserve, readiness.tired, readiness.heavyLoad,
                readiness.footing and readiness.footing.tree, readiness.close)
        end
        return context(actor, snapshot, target, weapon, readiness)
    end
end

function Counters.start()
    rows, visuals = {}, {}
end

function Counters.stop()
    local measured, visualRows = rows, visuals
    rows, visual, visuals = nil, nil, nil
    assert(#measured > 0, "no measured combat decisions")
    return "decision,open_segments,full_edges,unique_edges,batches,capped_batches,largest_batch,"
        .. "kiting_calls,unique_kiting,unique_kiting_inputs\n" .. table.concat(measured, "\n"),
        "checks,deferred,strike_calls,protected_calls,barrier_reads,unique_barriers\n" .. table.concat(visualRows, "\n")
end

LF_COMBAT_CPU_COUNTERS = Counters