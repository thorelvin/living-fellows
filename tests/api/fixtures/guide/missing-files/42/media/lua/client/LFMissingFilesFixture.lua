-- SPDX-License-Identifier: MIT
-- The kit must name this file as the one asking for something that isn't there.
require "LFNoSuchFile"

local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "fixture.missing-files", name = "Missing files", version = "1.0", api = "1.0",
})
assert(lf.notes.define { name = "gate", title = "Back gate", text = "Two lines.\n\nDamn, it rained." })
