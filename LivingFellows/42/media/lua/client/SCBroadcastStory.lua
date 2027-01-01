-- SPDX-License-Identifier: MIT
-- The Last Broadcast in the list of story starts: what the player reads
-- before choosing it, who is there, and what stays away. It is LF's own
-- story, so no add-on is involved.
local SC = LivingFellows
local Story = {}
SC.BroadcastStory = Story

Story.owner = "living-fellows"
Story.person = "marla"

-- Nobody else turns up. The player and Marla are alone with the voice.
local CONTENT = { survivors = false, firstMeeting = false, households = false, bandits = false, strangeFolk = false }

local function text(key, fallback) return SC.GameplayUtil.text(key, fallback) end

-- gentle: played without the ending in which Marla takes her own life.
local function choices()
    return {
        { name = "last-broadcast", gentle = false,
            label = text("UI_SC_Broadcast_Title", "The Last Broadcast"),
            description = text("UI_SC_Broadcast_Text", "Marla Vance still sits at the night desk of a radio station in Irvington. Every night she hears somebody sending from the Crossroads Mall, and she writes it all down. She could use a second pair of ears. This story deals with suicide. You can also choose it without that ending.") },
        { name = "last-broadcast-gentle", gentle = true,
            label = text("UI_SC_Broadcast_GentleTitle", "The Last Broadcast, without suicide"),
            description = text("UI_SC_Broadcast_GentleText", "The same story, but Marla can't take her own life. Marla Vance still sits at the night desk of a radio station in Irvington. Every night she hears somebody sending from the Crossroads Mall, and she writes it all down. She could use a second pair of ears.") },
    }
end

local function place() return text("UI_SC_Broadcast_Place", "A radio station in Irvington") end

local function marla()
    return {
        key = Story.person, how = "appear",
        identity = { forename = "Marla", surname = "Vance", gender = "female", personality = "caring",
            background = "electrician" },
        appearance = { hair = "Bun", hairColor = { 0.60, 0.58, 0.55 }, clothes = {
            "Base.Jumper_RoundNeck", "Base.Trousers_Black", "Base.Shoes_Brown", "Base.Glasses_Reading" } },
        kit = { "Base.Headphones", "Base.Notebook", "Base.Pen" },
    }
end

-- The rows the new-game menu shows, before any world exists.
function Story.rows()
    local rows = {}
    for index, choice in ipairs(choices()) do
        rows[index] = { id = Story.owner .. ":" .. choice.name, label = choice.label, description = choice.description,
            people = 1, content = SC.Config.storyList(CONTENT), site = place(), siteKey = "irvington-studio" }
    end
    return rows
end

-- Once a game start, when the add-ons' stories are in. A second world in the
-- same session finds them already there.
function Story.bind()
    if SC.BroadcastMarla then
        SC.BroadcastMarla.bind()
        SC.BroadcastMarla.install()
    end
    if SC.BroadcastMall then SC.BroadcastMall.install() end
    if SC.BroadcastEnding then SC.BroadcastEnding.install() end
    local Studio = SC.BroadcastStudio
    for _, choice in ipairs(choices()) do
        local accepted, reason, path = SC.Scenarios.define({
            own = true, id = Story.owner .. ":" .. choice.name, owner = Story.owner, name = choice.name,
            label = choice.label, description = choice.description, people = { marla() }, content = CONTENT,
            site = { label = place(), room = Studio.room, at = Studio.player, approach = Studio.approach, wing = Studio },
            siteKey = "irvington-studio",
            enabled = function() return true end,
            run = function() SC.Broadcast.begin(choice.gentle) end,
        })
        if not accepted and reason ~= "scenario_name_taken" then
            SC.Diagnostics.report("last-broadcast", nil, "story start unavailable", tostring(reason) .. " " .. tostring(path))
        end
    end
end

return Story
