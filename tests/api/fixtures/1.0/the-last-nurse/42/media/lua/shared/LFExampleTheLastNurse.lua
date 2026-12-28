-- SPDX-License-Identifier: MIT
-- The Last Nurse. This file is the whole story: change the person and the
-- lines to make your own. LastNurseStory.lua does the work behind it.
require "LastNurseStory"

local story, reason = LastNurseStory {
    id = "example.last-nurse",
    name = "The Last Nurse",
    version = "1.0.0",
}
if not story then
    print("[The Last Nurse] " .. tostring(reason))
    return
end

local ok, why = story.defineSurvivor {
    key = "sarah",
    name = "Sarah Miller",
    gender = "female",
    background = "nurse",
    skills = { Doctor = 5 },
    farewell = "Goodbye.",
    dialogue = {
        text = "I was a nurse. If we find someone wounded, will you stop to help?",
        choices = {
            { label = "I promise.", unlockRecruitment = true,
                reply = "Then I'm coming with you. Ask me along when you're ready." },
            { label = "I can't make that promise.",
                reply = "I understand. Come back if you change your mind." },
        },
    },
}
if not ok then print("[The Last Nurse] " .. tostring(why)) end
