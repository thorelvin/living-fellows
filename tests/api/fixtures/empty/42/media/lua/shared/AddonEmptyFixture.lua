-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"

-- Register an add-on with no definitions, listeners or tasks.
assert(API.addon {
    id = "lf-fixture.api-empty",
    name = "Living Fellows Empty API Fixture",
    version = "1.0.0",
    api = "1.0",
})
