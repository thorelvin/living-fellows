-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local handle = assert(API.addon {
    id = "fixture.folk-u2", name = "Folk API Fixture", version = "1.0.0", api = "1.0",
})

FolkU2Fixture = { handle = handle, recruitmentChecks = 0 }
for _, row in ipairs({
    { "post", { rooms = { "Garage" } } },
    { "pace", { roomContains = { "WorkShop" } } },
    { "landmark", { landmark = true } },
    { "roadside", { roadside = true } },
}) do
    local spec = {
        name = row[1], where = row[2], moves = row[1],
        identity = { forename = "June", surname = "Fixture", gender = "female", personality = "caring" },
        appearance = { outfit = "Farmer" }, kit = { "Base.Hammer" },
        canRecruit = function(story)
            assert(type(story) == "table" and type(story.stage) == "string")
            assert(story.id == nil and story.site == nil and story.actor == nil)
            FolkU2Fixture.person = story.person
            local ready = story.stage == "traded"
            story.stage = "fixture_mutation"
            FolkU2Fixture.recruitmentChecks = FolkU2Fixture.recruitmentChecks + 1
            return ready
        end,
    }
    assert(handle.folk.define(spec))
    spec.identity.forename = "Changed"
    spec.kit[1] = "Base.Nails"
end
