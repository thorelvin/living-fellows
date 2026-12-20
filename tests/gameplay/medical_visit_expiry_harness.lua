-- SPDX-License-Identifier: MIT
-- Drive real camp leases with the exact recovery capability absent or failing.
local SC, fixture = LivingFellows, LivingFellows.TestFixture
local Life, Work = SC.BaseLife, SC.BaseWork
local originalReconcile, originalEvents = Work.reconcileExpiredJob, SC.Lifecycle.jobEvents
local medic = fixture.actor("sc-visit-expiry-medic", 4, 4, {})
local patient = fixture.actor("sc-visit-expiry-patient", 5, 4, {})
fixture.registry[medic.id] = { id = medic.id, actor = medic, recruited = true }
fixture.registry[patient.id] = { id = patient.id, actor = patient, recruited = true }

local noisyReason = "medical_visit_recovery_pending\n" .. string.rep("x", 160)
local normalizedReason = string.sub(string.gsub(noisyReason, "[%c]", ""), 1, 160)
local cases = {
    { name = "missing work module", absent = "module", blocker = "base_work_recovery_unavailable" },
    { name = "missing reconciler", absent = "method", blocker = "base_work_recovery_unavailable" },
    { name = "throws", throws = true, blocker = normalizedReason },
    { name = "refuses", refusal = noisyReason, blocker = normalizedReason },
    { name = "refuses without reason", blocker = "expired_job_recovery_pending" },
}

local function testExpiry(state, case)
    Life.reset()
    assert(Life.create(medic:getSquare(), "Medical expiry camp"))
    assert(Life.assign(medic.id, "medic", true))
    assert(Life.assign(patient.id, "generalist", true))
    local queued, job = Life.enqueueJob({
        type = "replace_bandage", assignedId = medic.id,
        target = { x = 5, y = 4, z = 0, patientId = patient.id },
    })
    assert(queued and Life.claimJob(medic.id) == job and job.state == "reserved", "fixture must hold a real visit")
    if state == "active" then assert(Life.touchJob(job.id, medic.id, state)) end
    local lease, updated, target = job.leaseUntil, job.updatedAt, job.target
    local calls, finishes, recovered = 0, 0, false
    SC.Lifecycle.jobEvents = { endJob = function(subject, outcome)
        assert(subject == job and outcome == "cancelled", "lease recovery emitted the wrong work notice")
        finishes = finishes + 1
    end }
    local function reconcile(subject, owner)
        assert(subject == job and owner == medic.id, "recovery elected a different visit owner")
        calls = calls + 1
        if recovered then return true end
        if case.throws then error(noisyReason, 0) end
        return false, case.refusal
    end

    if case.absent == "module" then
        SC.BaseWork = nil
    elseif case.absent == "method" then
        Work.reconcileExpiredJob = nil
    else
        Work.reconcileExpiredJob = reconcile
    end
    fixture.clock = lease
    local okay, held = pcall(Life.jobFor, medic.id)
    assert(okay, "reconciler failure escaped expiry: " .. tostring(held))
    assert(held == job and Life.job(job.id) == job and job.state == state and job.target == target
        and job.assignedId == medic.id and job.reservedBy == medic.id
        and job.leaseUntil == lease and job.updatedAt == updated and finishes == 0,
        "failed recovery must retain its exact visit, holder, and lease")
    assert(calls == (case.absent and 0 or 1), "lease expiry must reconcile at most once per attempt")
    assert(job.blocker == case.blocker, "unexpected blocker: " .. tostring(job.blocker))

    SC.BaseWork, Work.reconcileExpiredJob = Work, reconcile
    recovered = true
    fixture.clock = lease + 1
    assert(Life.jobFor(medic.id) == nil and Life.job(job.id) == job and job.state == "pending"
        and job.reservedBy == nil and job.leaseUntil == 0 and job.target == target
        and job.assignedId == medic.id and finishes == 1,
        "successful retry releases the exact lease once without dropping the visit")
    assert(calls == (case.absent and 1 or 2), "retry must call the same reconciler once")
end

local failures = {}
for _, state in ipairs({ "reserved", "active" }) do
    for _, case in ipairs(cases) do
        local okay, reason = pcall(testExpiry, state, case)
        SC.BaseWork, Work.reconcileExpiredJob = Work, originalReconcile
        SC.Lifecycle.jobEvents = originalEvents
        if not okay then failures[#failures + 1] = state .. " / " .. case.name .. ": " .. tostring(reason) end
    end
end
assert(#failures == 0, table.concat(failures, "\n"))
SC_TEST_REPORT = "MEDICAL_VISIT_EXPIRY_PASS cases=" .. (#cases * 2)
