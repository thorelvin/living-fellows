-- SPDX-License-Identifier: MIT
local api = require "LivingFellowsAPI"
local addon = assert(api.addon {
    id = "fixture.folk-behavior", name = "Folk Behavior Fixture", version = "1.0.0", api = "1.2",
})
local calls = { enabled = 0, choose = 0, recruit = 0, allowed = true }
FolkBehaviorFixture = calls

local function inspect(story, context)
    assert(type(story) == "table" and getmetatable(story) == nil
        and type(story.stage) == "string", "story snapshot")
    for key in pairs(story) do assert(key == "stage", "private story field: " .. key) end
    if context == nil then return end
    assert(getmetatable(context) == nil and context.near == true and context.day == 3
        and context.hour == 13.5 and context.standing == "wary", "interaction context")
    assert(context.actor == nil and context.player == nil and context.x == nil, "private context field")
end

local identity = { forename = "Mae", surname = "Fixture", gender = "female", personality = "caring" }
assert(addon.folk.define {
    name = "post", identity = identity, where = { rooms = { "GARAGE" } }, moves = "post",
    appearance = { outfit = "Farmer" }, firstDay = 5, kit = { "Base.Hammer" },
    lines = {
        greet = { "Mind the step." },
        answer = { "I reckon I can.", "See how the day goes." },
    },
    menu = {
        { name = "ask", label = "Ask Mae", available = function(story, context)
            inspect(story, context)
            calls.enabled = calls.enabled + 1
            story.stage, context.standing = "enabled mutation", "hostile"
            return calls.allowed
        end, run = function(story, context)
            inspect(story, context)
            assert(story.stage ~= "enabled mutation", "choose reused the enabled story")
            calls.choose = calls.choose + 1
            story.stage = "choose mutation"
            if calls.mode == "decline" then return nil end
            if calls.mode == "invalid" then return { say = "unknown", stage = "invalid" } end
            if calls.mode == "throw" then error("fixture callback failed") end
            return { stage = "traded", say = "answer" }
        end },
    },
    canRecruit = function(story)
        inspect(story)
        calls.recruit = calls.recruit + 1
        local accepted = story.stage == "traded"
        story.stage = "recruit mutation"
        return accepted
    end,
})
for _, row in ipairs({
    { "pace", { roomContains = { "WorkShop" } } },
    { "landmark", { landmark = true } },
    { "roadside", { roadside = true } },
}) do
    assert(addon.folk.define {
        name = row[1], where = row[2], moves = row[1],
        identity = { forename = identity.forename, surname = identity.surname, gender = identity.gender,
            personality = row[1] == "pace" and "cautious" or nil },
        appearance = { outfit = "Farmer" },
        canRecruit = row[1] == "pace" and function() return true end or nil,
    })
end
