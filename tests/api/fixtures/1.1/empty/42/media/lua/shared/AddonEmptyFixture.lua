-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"

-- This fixture uses the API 1.0 minimum so it can boot before any 1.1 surface ships.
assert(API.addon {
    id = "lf-fixture.api-empty",
    name = "Living Fellows Empty API Fixture",
    version = "1.0.0",
    api = "1.0",
})
