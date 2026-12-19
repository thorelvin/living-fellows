-- SPDX-License-Identifier: MIT
-- Time the real update calls behind the frozen dispatch and role grid rows.
local F = CampWorkerLoop
local update = LivingFellows.BaseWork.update
local clock = assert(SC_TEST_NANO_TIME, "worker benchmark clock unavailable")
local rounds = assert(SC_TEST_WORKER_BENCHMARK_ROUNDS)
local suites = { dispatch = {}, grid = {} }

for _, case in ipairs(F.cases) do
    local name = string.match(case.name, "^([^/]+)/")
    local cases = suites[name]
    if cases then
        assert(case.action == "update", case.name .. " is not a worker update")
        cases[#cases + 1] = case
    end
end

local function measure(cases, samples)
    for _, case in ipairs(cases) do
        local ctx = F.new()
        case.setup(ctx)
        local started = clock()
        local okay, reason = pcall(update, ctx.actor, ctx.player, ctx.runtime)
        local elapsed = clock() - started
        ctx.cleanup()
        assert(okay, case.name .. ": " .. tostring(reason))
        samples[#samples + 1] = elapsed
    end
end

local function report(name)
    local cases = suites[name]
    assert(#cases > 0, "missing worker benchmark cases: " .. name)
    local samples, reportLines = {}, {}
    for round = -2, rounds do
        if round > 0 then
            local start = #samples
            measure(cases, samples)
            local total = 0
            for i = start + 1, #samples do total = total + samples[i] end
            reportLines[#reportLines + 1] = string.format(
                "CAMP_WORKER_SAMPLE group=%s round=%d calls=%d mean_ns=%.3f",
                name, round, #cases, total / #cases)
        else
            measure(cases, {})
        end
    end
    table.sort(samples)
    local count = #samples
    local lower, upper = math.floor((count + 1) / 2), math.ceil((count + 1) / 2)
    reportLines[#reportLines + 1] = string.format(
        "CAMP_WORKER_TIMING group=%s cases=%d rounds=%d calls=%d median_ns=%.3f",
        name, #cases, rounds, count, (samples[lower] + samples[upper]) / 2)
    return table.concat(reportLines, "\n")
end

SC_TEST_REPORT = SC_TEST_REPORT .. "\n" .. report("dispatch") .. "\n" .. report("grid")
