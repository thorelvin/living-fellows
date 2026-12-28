-- SPDX-License-Identifier: MIT
-- Standalone plain-data input. Runs at file load without the draft checker.
local lf = assert(LivingFellows.API.addon {
    id = "draft.export", name = "Price household", version = "1", api = "1.0",
})
assert(lf.groups.define {
    name = "price", kind = "household",
    where = { at = { x = 12093, y = 6729, z = 0 } },
    members = {
        { identity = { forename = "June", surname = "Price", gender = "female" } },
        { identity = { forename = "Cal", surname = "Price", gender = "male" } },
    },
})
SC_TEST_EXPORTED_PRICE = lf
