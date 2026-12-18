-- SPDX-License-Identifier: MIT
local Activities = assert(LivingFellows.DowntimeActivities)
local checks = 0

local function check(activity, expected, label)
    checks = checks + 1
    assert(Activities.of(activity) == expected, "downtime classifier case " .. label)
end

local foreign = { id = "foreign" }
for _, row in ipairs(Activities.rows) do
    local id = row.id
    check({ kind = id }, row, id .. "/raw")
    check({ kind = id, definition = foreign, fact = { activity = "foreign" } },
        row, id .. "/stale definition")
    check({ kind = id, entered = true, startedAt = 1000, fact = { activity = id } },
        row, id .. "/legacy runtime")
    check({ activity = id, completedAt = 1000 }, nil, id .. "/saved fact")
    local active = { kind = id }
    assert(Activities.bindActivity(active) == active and active.definition == row, id .. " did not bind")
    active.kind = "unknown"
    assert(Activities.bindActivity(active) == active and active.definition == row, id .. " bound again")
end

check(nil, nil, "missing activity")
check(false, nil, "false activity")
check("sit", nil, "raw string")
check(1000, nil, "raw number")
check(function() end, nil, "function")
check(SC_TEST_JAVA_OBJECT, nil, "Java object")
check({}, nil, "empty table")
check({ kind = false }, nil, "false kind")
check({ kind = 0 }, nil, "numeric kind")
check({ kind = 0 / 0 }, nil, "NaN kind")
check({ kind = {} }, nil, "table kind")
check({ kind = function() end }, nil, "function kind")
check({ kind = "" }, nil, "blank kind")
check({ kind = "unknown", definition = Activities.rows[1] }, nil, "unknown kind")
check({ type = "sit", definition = Activities.rows[1] }, nil, "non-activity descriptor")
check(setmetatable({}, { __index = function() error("runtime activity kind must be raw") end }),
    nil, "implicit kind")
local unknown = { kind = "unknown" }
assert(Activities.bindActivity(unknown) == unknown and unknown.definition == false,
    "unknown activity must remember the missing definition")
unknown.kind = "sit"
assert(Activities.bindActivity(unknown).definition == false, "unknown activity bound again")
assert(Activities.bindActivity(nil) == nil, "missing activity should stay absent")
SC_TEST_REPORT = "DOWNTIME_ACTIVITIES_OF_PASS checks=" .. checks
