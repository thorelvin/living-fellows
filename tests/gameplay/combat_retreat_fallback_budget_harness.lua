-- SPDX-License-Identifier: MIT
local matrix, f = SC_COMBAT_RETREAT_MATRIX, LivingFellows.TestFixture

local function check(name, routes, answer)
    local result = matrix.runRetreat(f, name, {
        escape = true, alternatives = true, extendedAlternatives = true,
        blocked = "second", otherReservation = "third",
        routes = routes, moves = { engine_escape = true }, answer = answer,
    })
    local requests = {}
    for _, call in ipairs(result.calls) do
        if call.method == "request" then requests[#requests + 1] = call.source end
    end
    assert(table.concat(requests, ",") == "first_route,fourth_route,fifth_route,sixth_route,seventh_route",
        name .. " did not spend exactly four slots on distinct eligible fallbacks: " .. table.concat(requests, ","))
    return result
end

local last = check("last-eligible-fallback", { seventh_route = true }, "seventh_route")
assert(last.after.route == "25:24:0" and last.reason == "native_seventh_route",
    "the last eligible fallback was not claimed")
local capped = check("no-fifth-fallback", { eighth_route = true }, "engine_escape")
assert(capped.after.route == "29:24:0" and capped.reason == "retreating",
    "the fifth distinct fallback bypassed the cap")
SC_TEST_REPORT = "COMBAT_RETREAT_FALLBACK_BUDGET_PASS cases=2"
