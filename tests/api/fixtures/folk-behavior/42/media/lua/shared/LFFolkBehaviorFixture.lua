-- SPDX-License-Identifier: MIT
local api = require "LivingFellowsAPI"
local addon = assert(api.addon {
    id = "fixture.folk-behavior", name = "Folk Behavior Fixture", version = "1.0.0", api = "1.0",
})
local calls = { enabled = 0, choose = 0, recruit = 0, allowed = true }
FolkBehaviorFixture = calls

local english = {
    UI_FolkFixture_Mae = "Mae",
    UI_FolkFixture_Ask = "Ask Mae",
    UI_FolkFixture_Greet = "Mind the step.",
    UI_FolkFixture_Answer = "I reckon I can.",
}
local portuguese = {
    UI_FolkFixture_Mae = "Maia",
    UI_FolkFixture_Ask = "Fale com a Maia",
    UI_FolkFixture_Answer = "Posso, sim.",
}
SCBridge = SCBridge or {}
SCBridge.addonEnglishText = function(key)
    if not calls.uninstalled then return english[key] end
end
SCBridge.addonLocaleText = function(key)
    if calls.uninstalled then return nil end
    if calls.locale == "PTBR" then return portuguese[key] end
    return english[key]
end

local function inspect(story, context, person)
    assert(type(story) == "table" and getmetatable(story) == nil
        and type(story.stage) == "string", "story snapshot")
    assert(story.person == person, "wrong recruitment person")
    for key in pairs(story) do
        assert(key == "stage" or (person and key == "person"), "private story field: " .. key)
    end
    if context == nil then return end
    assert(getmetatable(context) == nil and context.near == true and context.day == 3
        and context.hour == 13.5 and context.standing == "wary", "interaction context")
    assert(context.actor == nil and context.player == nil and context.x == nil, "private context field")
end

local identity = { forename = "Mae", surname = "Fixture", gender = "female", personality = "caring" }
assert(addon.folk.define {
    name = "post", where = { rooms = { "GARAGE" } }, moves = "post",
    identity = { forename = { translate = "UI_FolkFixture_Mae" }, surname = identity.surname,
        gender = identity.gender, personality = identity.personality },
    appearance = { outfit = "Farmer" }, firstDay = 5, kit = { "Base.Hammer" },
    lines = {
        greet = { { translate = "UI_FolkFixture_Greet" } },
        answer = { { translate = "UI_FolkFixture_Answer" }, "See how the day goes." },
    },
    menu = {
        { name = "ask", label = { translate = "UI_FolkFixture_Ask" }, available = function(story, context)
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
            if calls.mode == "spoken_decline" then return { say = "answer" } end
            if calls.mode == "invalid" then return { say = "unknown", stage = "invalid" } end
            if calls.mode == "throw" then error("fixture callback failed") end
            return { stage = "traded", say = "answer" }
        end },
    },
    canRecruit = function(story)
        inspect(story, nil, "sc-u2-folk-actor")
        calls.recruit = calls.recruit + 1
        local accepted = story.stage == "traded"
        story.stage = "recruit mutation"
        return accepted
    end,
})
local accepted, reason = addon.folk.define {
    name = "missing-text", where = { rooms = { "garage" } }, moves = "post",
    identity = identity, appearance = { outfit = "Farmer" },
    lines = { greet = { { translate = "UI_FolkFixture_Missing" } } },
}
assert(not accepted and reason == "text_key_not_found", "missing English Folk line registered")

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
        canRecruit = row[1] == "pace" and function(story)
            inspect(story, nil, "sc-u2-folk-orphan")
            return true
        end or nil,
    })
end
