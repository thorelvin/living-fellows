-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local function addon(id)
    return assert(API.addon { id = id, name = "Seal Refusal", version = "1", api = "1.0" })
end
for index = 1, 4 do
    local filler = addon("fixture.seal-fill" .. index)
    for target = 1, 2 do
        assert(filler.targets.define { name = "rule" .. target, modDataKey = "SealRefusalFixture", rule = "ignore" })
    end
end
local lf = addon("fixture.seal-refusal")
assert(lf.targets.define { name = "over_limit", modDataKey = "SealRefusalFixture", rule = "ignore" })
