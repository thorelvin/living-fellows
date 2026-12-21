-- SPDX-License-Identifier: MIT
local api = require "LivingFellowsAPI"
local lf = assert(api.addon { id = "fixture.field-paths", name = "Field Paths", api = "1.2", version = "1.0" })
local function check(expected, expectedResult, result, reason, path)
    assert(result == expectedResult and type(reason) == "string" and path == expected,
        "incorrect registration result for " .. expected .. ": " .. tostring(reason) .. " at " .. tostring(path))
end

check("name", nil, lf.voice.define("bad.name", { common = { "Clear enough to cross." } }))
check("label", false, lf.jobs.define { name = "patrol", label = " ", affinity = { guard = 3 } })
check("label", false, lf.downtime.define {
    name = "sit_by_window", label = "\194\160", family = "habits", place = "seat", pose = "work_hands",
})
check("restore", false, lf.save.section { entries = 2, depth = 1, capture = function() return {} end, restore = false })
check("items[2]", false, lf.supplies.define {
    name = "parts", label = "Parts", items = { "Base.Twine", false },
})
check("where.roomContains[2]", false, lf.folk.define {
    name = "host", identity = { forename = "June", surname = "Parker", gender = "female" },
    appearance = { outfit = "Hobbyist" }, moves = "pace", where = { roomContains = { "garage", false } },
})
print("P1_REFUSAL_TUPLES_PASS fields=6")
