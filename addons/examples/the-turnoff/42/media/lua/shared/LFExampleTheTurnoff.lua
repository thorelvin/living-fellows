-- SPDX-License-Identifier: MIT
-- The Turnoff. Nora walks in, tells her story and asks you to walk with her.
-- In the end you choose: stay together, or let her go on alone. Shows a scene
-- with several lines, a walk together, and a story that survives any reload.
-- How it works: story.stage says where we are. Every 2.5 seconds advance()
-- looks at the stage and does one small thing. Nothing depends on one event.
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.0") then return end

local lf = assert(API.addon {
    id = "example.turnoff", name = "The Turnoff", version = "1.0.0", api = "1.0",
})
local NORA, QUEST, RADIUS = "nora", "turnoff", 4
-- Saved with the world. The stages, in order: waiting, approaching,
-- introduction, invitation, preparing, escorting, deciding, then joining or
-- leaving. It ends with together, apart or lost.
local story = assert(lf.save.data { stage = "waiting", nextBeat = 1, attempts = 0 })
local ready, noteDirty = false, true
-- These belong to this session only. They are made again after a load.
local scene, watch
-- The opening. "who" speaks, "think" is the player's thought, and "wait" is a
-- pause in seconds.
local introduction = {
    { who = NORA, say = "My brother said he'd wait at the turnoff. That's where I was headed.", wait = 3 },
    { think = "She keeps looking past me, back the way I came.", wait = 3 },
    { who = NORA, say = "Walk back there with me? I don't much like that road on my own." },
}

-- Always change the stage here, so the notebook is written again too.
local function setStage(stage)
    story.stage, noteDirty = stage, true
end

local function ended()
    return story.stage == "together" or story.stage == "apart" or story.stage == "lost"
end

-- She can only join after the player chose to stay together.
local function canRecruit(context)
    return ready and story.stage == "joining" and context.person == lf.people.find(NORA)
end


-- Writes the notebook from the saved story, and only when something changed.
local function updateNotebook()
    if not noteDirty or not story.heard then return end
    local entry = lf.quests.get(QUEST)
    -- A finished entry stays as it is.
    if entry and entry.state ~= "open" then
        noteDirty = false
        return
    end
    local text = "Nora said her brother would wait at the turnoff."
    if story.stage == "joining" then
        text = "Nora will come along if I ask her."
    elseif story.stage == "together" then
        text = "Her brother wasn't at the turnoff. Nora came with me."
    elseif story.stage == "leaving" then
        text = "Nora's going on alone. I'll give her room."
    elseif story.stage == "apart" then
        text = "Her brother wasn't there. Nora went on to look for him."
    elseif story.stage == "lost" then
        text = "The walk with Nora fell through."
    end
    local written = lf.quests.set(QUEST, {
        title = "The turnoff", giver = "Nora Vance", text = text,
        at = story.at, place = story.place or "The turnoff",
        steps = {
            { text = "Reach the turnoff", done = story.visited == true },
            { text = "Bring Nora to the turnoff", done = story.arrived == true },
            { text = "Decide where to go from here", done = story.stage == "apart" or story.stage == "together" },
        },
    })
    noteDirty = false
    if written and ended() then
        lf.quests.finish(QUEST, story.stage == "lost" and "failed" or "done")
    end
end

-- Four tries, half an hour apart. The position is remembered: it becomes the
-- turnoff she talks about.
local function startArrival(hour)
    if story.attempts >= 4 or hour < (story.retryAt or 0) then return end
    local player = getPlayer()
    if not player or player:getZ() ~= 0 then return end
    local at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = 0 }
    story.attempts, story.retryAt = story.attempts + 1, hour + 0.5
    local request = lf.people.spawn {
        key = NORA, how = "walk_in", recruited = false, stayGameHours = 24, at = at,
        identity = { forename = "Nora", surname = "Vance", gender = "female" },
        canRecruit = canRecruit,
    }
    if request then
        local place = lf.places.describe(at)
        local words = place and place.text
        story.at, story.request = at, request
        story.place = words and #words <= 96 and words or nil
        setStage("approaching")
    elseif story.attempts == 4 then
        setStage("lost")
    end
end

-- Poll while the scene is running as well as after it ends.
local function readScene()
    if scene then
        local outcome, _, beat = lf.people.sceneStatus(scene)
        if beat then story.nextBeat = beat + 1 end
        if outcome == "pending" then return end
        scene = nil
    end
    if story.nextBeat > #introduction then
        story.heard = true
        setStage("invitation")
    end
end

-- "from" carries on where an interrupted scene stopped.
local function hearNora(id)
    if story.stage ~= "introduction" or scene or id ~= lf.people.find(NORA) then return end
    scene = lf.people.playScene { people = { [NORA] = id }, beats = introduction, from = story.nextBeat }
end

local function markVisit()
    if story.visited then return end
    story.visited, noteDirty = true, true
end

-- Watch the place only while it matters, and take the watch away afterwards.
local function watchTurnoff()
    if story.heard and not ended() and not story.visited then
        if not watch then
            local at = story.at
            watch = lf.places.watch({ x = at.x, y = at.y, z = at.z, radius = RADIUS }, markVisit)
        end
    elseif watch then
        lf.places.unwatch(watch)
        watch = nil
    end
end

-- The walk is over. This is the one place that decides what it meant.
local function settleEscort(id, outcome)
    story.escort = nil
    if outcome == "arrived" then
        -- Arrival also proves the player was inside, even if the watch started
        -- there or the save reopened there.
        markVisit()
        story.arrived = true
        setStage("deciding")
        if id then lf.people.say(id, "He isn't here. He might've gone on ahead.") end
    elseif outcome == "died" then
        setStage("lost")
    else
        -- A restored escort keeps its handle. A missing or unsuccessful
        -- escort makes the offer available again.
        setStage("invitation")
    end
end

local function readEscort(id)
    local outcome, reason = lf.people.escortStatus(story.escort)
    if outcome == "pending" or reason == "api_unavailable" then return end
    if reason == "escort_not_found" then
        -- A saved escort reads pending while Nora loads. If the result has expired,
        -- wait until she is here before offering the walk again.
        local person = id and lf.people.get(id)
        if not person or not person.x or person.recruited then return end
    end
    settleEscort(id, outcome)
end

-- A tidy end when the story can't go on: stop the scene, stop the walk and let
-- her leave.
local function closeUnfinished(id)
    setStage("lost")
    if scene then
        lf.people.stopScene(scene)
        scene = nil
    end
    if story.escort then
        lf.people.stopEscort(story.escort)
        story.escort = nil
    end
    if id and not story.departureRequested then lf.people.leave(id) end
end

-- The heart of the story: one look, one step.
local function advance(hour)
    if ended() then return end
    local id, fate = lf.people.find(NORA)
    -- She is gone. If she left because we agreed on it, that is an ending too.
    if fate then
        if fate == "left" and story.stage == "leaving" and story.departureRequested then
            setStage("apart")
        else
            closeUnfinished(nil)
        end
        return
    end

    -- A day is the limit. An open story with no end would stay in the save forever.
    local expired = hour >= story.deadline
    if story.stage == "joining" and id and lf.companions.get(id) then
        if lf.companions.remember(id, "You walked back to the turnoff with me when I needed to look.") or expired then
            setStage("together")
        end
    elseif expired then
        closeUnfinished(id)
    elseif story.stage == "leaving" then
        if id and not story.departureRequested and lf.people.leave(id) then
            story.departureRequested = true
        end
    elseif story.stage == "waiting" then
        startArrival(hour)
    elseif story.stage == "approaching" then
        if id and lf.people.get(id) then
            setStage("introduction")
        else
            -- Two of these reasons mean "don't know". Only a certain failure counts.
            local status, reason = lf.people.spawnStatus(story.request)
            if status == "failed" and reason ~= "spawn_not_found" and reason ~= "api_unavailable" then
                story.request = nil
                setStage(story.attempts < 4 and "waiting" or "lost")
            end
        end
    elseif story.stage == "introduction" then
        readScene()
    elseif story.stage == "preparing" and id then
        story.escort = lf.people.escort(id, { at = story.at, radius = RADIUS, hours = 6 }, function(result)
            if story.stage == "escorting" and result.handle == story.escort then
                settleEscort(result.id, result.outcome)
            end
        end)
        setStage(story.escort and "escorting" or "invitation")
    elseif story.stage == "escorting" then
        readEscort(id)
    end
end

local function checkStory()
    if not ready then return end
    local clock = getGameTime and getGameTime()
    if clock then
        local hour = clock:getWorldAgeHours()
        story.deadline = story.deadline or (hour + 24)
        advance(hour)
    end
    watchTurnoff()
    updateNotebook()
end

-- Two small helpers for the conversations: is it this stage, and go from one
-- stage to the next. choose checks again when the player clicks.
local function stageIs(stage)
    return function(id) return ready and story.stage == stage and id == lf.people.find(NORA) end
end

local function choose(from, to)
    local available = stageIs(from)
    return function(id)
        if not available(id) then return false end
        setStage(to)
        return true
    end
end

-- Functions aren't saved. This file runs at every load, so this line connects the
-- rule again.
assert(lf.people.setCanRecruit(NORA, canRecruit))
assert(lf.dialogue.define {
    -- Before the walk.
    name = "turnoff", start = "talk",
    nodes = {
        talk = {
            text = "I told him I'd be there before dark.",
            choices = {
                { label = "I'll walk back with you.", close = true,
                    available = stageIs("invitation"), run = choose("invitation", "preparing") },
                { label = "Give me a minute.", close = true },
            },
        },
    },
})
assert(lf.dialogue.define {
    -- At the turnoff.
    name = "decision", start = "talk",
    nodes = {
        talk = {
            text = "He isn't here. He might've gone on ahead.",
            choices = {
                { label = "Stay with me. We can look together.", next = "join",
                    available = stageIs("deciding"), run = choose("deciding", "joining") },
                { label = "I'll leave you here to look for him.", close = true,
                    available = stageIs("deciding"), run = choose("deciding", "leaving") },
                { label = "Give me a minute.", close = true },
            },
        },
        join = {
            text = "All right. Ask me along when you're ready.",
            choices = { { label = "All right.", close = true } },
        },
    },
})
local canListen = stageIs("introduction")
assert(lf.interactions.define {
    name = "listen", label = "Hear Nora out",
    available = function(id) return not scene and canListen(id) end,
    run = hearNora,
})
local canOffer, canDecide = stageIs("invitation"), stageIs("deciding")
assert(lf.interactions.define {
    name = "talk", label = "Talk about the turnoff",
    available = function(id) return canOffer(id) or canDecide(id) end,
    run = function(id)
        if canOffer(id) then
            lf.dialogue.open(id, QUEST)
        elseif canDecide(id) then
            lf.dialogue.open(id, "decision")
        end
    end,
})

-- Forget the last session and look at the saved story at once.
assert(lf.events.on("game.ready", function()
    ready, noteDirty = true, true
    scene, watch = nil, nil
    checkStory()
end))
assert(lf.tasks.every { name = "check_turnoff", lane = "background", intervalMs = 2500, run = checkStory })
