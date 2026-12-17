-- SPDX-License-Identifier: MIT
-- Attach the observers only to the real decision-loop test module.
SC_TEST_LOCAL_CAPTURES["SCDecision.lua"] = SC_TEST_LOCAL_CAPTURES["SCDecision.lua"]
    .. " decisionPreamble CANDIDATE_OFFERS DECISION_OWNERS OwnedActivity Follow Tactical"
SC_TEST_LOCAL_WRAPPERS = { ["SCDecision.lua"] = "evaluate" }

local Contracts = {}
SC_TEST_DECISION_LOOP_CONTRACTS = Contracts

local preambleFields = { "current", "currentKey", "intent", "lastHandledAt" }
local offerInputs = {
    actor = true, player = true, snapshot = true, commands = true, assessment = true,
    needs = true, state = true, current = true, candidates = true,
}
local trackingTables = setmetatable({}, { __mode = "k" })
local offerTrace, activeOffer = {}, nil
local holdEnds, stepVisits, evaluations = {}, {}, 0
local installed, currentUpdate
local updateTraces = {}

local function trackedContext(values)
    values = values or {}
    local function read(_, key)
        if activeOffer and not offerInputs[key] then
            activeOffer.reads[key] = true
        end
        return values[key]
    end
    local function write(_, key, value)
        if activeOffer then activeOffer.sets[key] = true end
        values[key] = value
    end
    local context = setmetatable({}, { __index = read, __newindex = write })
    trackingTables[context] = values
    return context
end

function SC_TEST_WRAP_LOCAL(module, name, original)
    assert(module == "SCDecision" and name == "evaluate")
    local function evaluateWithTrace(actor, player, snapshot, commands, assessment, needs, state, current)
        if installed then
            evaluations = evaluations + 1
            local context = state.candidateProviderContext
            if not context or not trackingTables[context] then
                state.candidateProviderContext = trackedContext(context)
            end
        end
        return original(actor, player, snapshot, commands, assessment, needs, state, current)
    end
    return evaluateWithTrace
end

local function fieldSet(fields)
    local result = {}
    for _, key in ipairs(fields) do
        assert(type(key) == "string" and not result[key], "duplicate contract field " .. tostring(key))
        result[key] = true
    end
    return result
end

local function checkOwners(probes)
    local seenKeys = {}
    for index, owner in ipairs(probes.DECISION_OWNERS) do
        if type(owner.hold) ~= "function" then
            local key = owner.currentKey
            local name = owner.owner or tostring(index)
            assert(type(key) == "string" and key ~= "", "decision owner has no key: " .. name)
            if key ~= owner.current then
                assert(not probes.DECISION_KINDS[key] and not seenKeys[key]
                        and not string.find(key, ":", 1, true),
                    "decision owner key collides: " .. name .. " " .. key)
                seenKeys[key] = true
            end
        end
    end
end

local function wrapPreamble(step)
    local writes = fieldSet(step.writes)
    local isHold = step.kind == "hold"
    assert(isHold or step.kind == "observer" or step.kind == "setup",
        "invalid preamble step kind: " .. step.name)
    assert(isHold or (#step.writes == 0 and not step.ownerWrites),
        "non-hold preamble declares state writes: " .. step.name)
    assert(not step.ownerWrites or (step.name == "owned_activity" and #step.writes == 0),
        "only owned_activity delegates its state writes")
    local run = step.run
    local function traceStep(ctx, entry)
        local state = ctx.state or (ctx.suppliedRuntime and ctx.suppliedRuntime.decision)
        local before = {}
        for _, key in ipairs(preambleFields) do before[key] = state and state[key] end
        local stopped, handled, reason = run(ctx, entry)
        stepVisits[step.name] = (stepVisits[step.name] or 0) + 1
        if stopped then
            assert(isHold, "non-hold preamble ended the update: " .. step.name)
            holdEnds[step.name] = (holdEnds[step.name] or 0) + 1
        end
        state = ctx.state or state
        local changed = {}
        for _, key in ipairs(preambleFields) do
            if (state and state[key]) ~= before[key] then
                changed[#changed + 1] = key
                if not isHold or (stopped and not step.ownerWrites) then
                    assert(writes[key], "preamble " .. step.name .. " wrote undeclared " .. key)
                end
            end
        end
        if #changed > 0 then currentUpdate.writes[step.name] = changed end
        if stopped then currentUpdate.endedBy = step.name end
        return stopped, handled, reason
    end
    step.run = traceStep
end

local function wrapOffer(entry)
    local trace = { reads = {}, sets = {}, calls = 0 }
    offerTrace[entry] = trace
    local run = entry.run
    local function traceOffer(context, descriptor)
        assert(trackingTables[context], "untracked candidate context: " .. descriptor.name)
        trace.calls = trace.calls + 1
        local previous = activeOffer
        activeOffer = trace
        local okay, failure = pcall(run, context, descriptor)
        activeOffer = previous
        if not okay then error(failure, 0) end
    end
    entry.run = traceOffer
end

-- A released context keeps only its pool link (and the preamble's bound
-- fire callback). Anything else would hold actors or world objects between
-- updates, and could hand a stale value to the next borrower.
local idleKeeps = { next = true }
local preambleKeeps = { next = true, settleCampFire = true }

local function assertIdleChain(label, ctx, keeps)
    local visited = 0
    while ctx ~= nil do
        visited = visited + 1
        assert(visited <= 64, label .. " context pool has a cycle")
        local fields = trackingTables[ctx] or ctx
        for key in pairs(fields) do
            assert(keeps[key], label .. " context kept " .. tostring(key) .. " after release")
        end
        ctx = fields.next
    end
end

function Contracts.assertPoolsIdle(state)
    local probes = assert(SC_TEST_CAPTURED_LOCALS.SCDecision)
    assertIdleChain("owned activity", probes.OwnedActivity.spare, idleKeeps)
    assertIdleChain("follow", probes.Follow.available, idleKeeps)
    assertIdleChain("tactical", probes.Tactical.available, idleKeeps)
    assertIdleChain("spare preamble", probes.decisionPreamble.spareContext, preambleKeeps)
    if type(state) == "table" then
        assertIdleChain("preamble", state.preambleContext, preambleKeeps)
        assertIdleChain("candidate offer", state.candidateProviderContext, idleKeeps)
    end
    Contracts.idleChecks = (Contracts.idleChecks or 0) + 1
end

function Contracts.install()
    local probes = assert(SC_TEST_CAPTURED_LOCALS.SCDecision)
    checkOwners(probes)
    for _, step in ipairs(probes.decisionPreamble.steps) do wrapPreamble(step) end
    -- The first read of the lazily computed leader-settled memo legitimately
    -- sees nil. Its context is cleared at the end of every evaluate.
    local earlier = { settled = true }
    for _, entry in ipairs(probes.CANDIDATE_OFFERS) do
        for _, key in ipairs(entry.reads) do
            assert(earlier[key], "candidate offer " .. entry.name .. " reads " .. key .. " before a producer")
        end
        for _, key in ipairs(entry.sets) do earlier[key] = true end
        wrapOffer(entry)
    end
    installed = probes
end

function Contracts.beginUpdate(name)
    currentUpdate = { name = name, writes = {} }
    updateTraces[#updateTraces + 1] = currentUpdate
end

function Contracts.endUpdate()
    currentUpdate = nil
end

function Contracts.verify()
    local holds, preambleCalls, offerCalls = 0, 0, 0
    for _, step in ipairs(installed.decisionPreamble.steps) do
        preambleCalls = preambleCalls + assert(stepVisits[step.name], "unobserved preamble step " .. step.name)
        if step.kind == "hold" then
            assert(holdEnds[step.name], "preamble hold never ended an update: " .. step.name)
            holds = holds + 1
        end
    end
    for _, entry in ipairs(installed.CANDIDATE_OFFERS) do
        local trace = offerTrace[entry]
        local reads, sets = fieldSet(entry.reads), fieldSet(entry.sets)
        assert(trace.calls == evaluations, "offer did not run in every evaluation: " .. entry.name)
        for key in pairs(trace.reads) do
            assert(reads[key], "candidate offer " .. entry.name .. " read undeclared " .. key)
        end
        for key in pairs(trace.sets) do
            assert(sets[key], "candidate offer " .. entry.name .. " wrote undeclared " .. key)
        end
        offerCalls = offerCalls + trace.calls
    end
    local terminatingHolds, changedFields = 0, 0
    for _, trace in ipairs(updateTraces) do
        if trace.endedBy then terminatingHolds = terminatingHolds + 1 end
        for _, fields in pairs(trace.writes) do changedFields = changedFields + #fields end
    end
    assert(#updateTraces > 0 and evaluations > 0, "missing decision contract traces")
    return "DECISION_CONTRACTS_PASS updates=" .. #updateTraces .. " hold_stages=" .. holds
        .. " terminated=" .. terminatingHolds .. " preamble_calls=" .. preambleCalls
        .. " preamble_writes=" .. changedFields .. " evaluations=" .. evaluations .. " offer_calls=" .. offerCalls
        .. " idle_pool_checks=" .. tostring(Contracts.idleChecks or 0)
end
