-- SPDX-License-Identifier: MIT
local api = require "LivingFellowsAPI"
local addon = assert(api.addon {
    id = "fixture.folk-recruit", name = "Folk Recruitment Fixture", version = "1.0.0", api = "1.2",
})
local rows = {}
FolkRecruitFixture = { handle = addon, rows = rows }

local function watch(name)
    assert(addon.events.on(name, function(payload)
        rows[#rows + 1] = { name = name, payload = payload }
    end))
end

watch("companion.recruited")
watch("folk.recruited")

for _, name in ipairs({ "post", "pace", "orphan" }) do
    assert(addon.folk.define {
        name = name,
        identity = { forename = "Mae", surname = "Fixture", gender = "female" },
        appearance = { outfit = "Farmer" },
        where = { rooms = { "garage" } },
        moves = name == "pace" and "pace" or "post",
        canRecruit = function() return true end,
    })
end
