-- SPDX-License-Identifier: MIT
-- A small helper for one survivor with one question. It is part of this
-- example, not of Living Fellows. Copy it into your own add-on and rename
-- the file and the function together, because all mods share one Lua space.
local API = require "LivingFellowsAPI"

function LastNurseStory(info)
    if not API or not API.supports("1.0") then return nil, "api_version_unsupported" end
    local lf, reason = API.addon { id = info.id, name = info.name, version = info.version, api = "1.0" }
    if not lf then return nil, reason end
    local defined = false

    -- Turns the author's table into conversation nodes: the question, and one
    -- reply for each choice. Returns nil and a reason when something is missing.
    local function conversation(survivor, unlock)
        local dialogue = survivor.dialogue
        if type(dialogue) ~= "table" or type(dialogue.choices) ~= "table" or #dialogue.choices < 1 then
            return nil, "invalid_story"
        end
        local question = { text = dialogue.text, choices = {} }
        local nodes = { question = question }
        for index, choice in ipairs(dialogue.choices) do
            if type(choice) ~= "table" or not choice.label or not choice.reply then return nil, "invalid_choice" end
            local node = "reply" .. index
            question.choices[index] = {
                label = choice.label, next = node,
                run = choice.unlockRecruitment == true and unlock or nil,
            }
            nodes[node] = {
                text = choice.reply,
                choices = { { label = survivor.farewell or "Goodbye.", close = true } },
            }
        end
        return { name = survivor.key, start = "question", nodes = nodes }
    end

    local function defineSurvivor(survivor)
        if defined then return false, "already_defined" end
        if type(survivor) ~= "table" or type(survivor.key) ~= "string" or type(survivor.name) ~= "string" then
            return false, "invalid_survivor"
        end
        -- "Sarah Miller" becomes a first and a last name.
        local forename, surname = survivor.name:match("^(%S+)%s+(.+)$")
        if not forename then return false, "invalid_survivor" end

        -- Recruitment stays closed until everything below is registered.
        local saved, open = nil, false
        local definition, invalid = conversation(survivor, function()
            -- This runs when the player makes the promise. It is saved with the world.
            saved.promised = true
            return true
        end)
        if not definition then return false, invalid end

        defined = true
        local why
        saved, why = lf.save.data { promised = false }
        if not saved then return false, why end
        -- Living Fellows asks this each time. Both must hold: set up, and promised.
        local function canRecruit() return open and saved.promised == true end
        local ok
        -- Functions aren't saved. This file runs at every load, so this line connects
        -- the rule again.
        ok, why = lf.people.setCanRecruit(survivor.key, canRecruit)
        if not ok then return false, why end
        ok, why = lf.dialogue.define(definition)
        if not ok then return false, why end
        -- Only for her, and only until she has joined or got her promise.
        local function offerAvailable(id)
            if not open or saved.promised or id ~= lf.people.find(survivor.key) then return false end
            local person = lf.people.get(id)
            return person ~= nil and person.recruited == false
        end
        ok, why = lf.interactions.define {
            name = survivor.key,
            label = "Speak with " .. forename,
            available = offerAvailable,
            run = function(id)
                if offerAvailable(id) then lf.dialogue.open(id, survivor.key) end
            end,
        }
        if not ok then return false, why end

        -- Ask for the person once. Only an arrival that surely failed is
        -- asked for again, and someone who died or left never comes back.
        ok, why = lf.events.on("game.ready", function()
            local id, fate = lf.people.find(survivor.key)
            local player = getPlayer()
            -- id means she is here. fate means she died or left. Either way: no new one.
            if id or fate or not player then return end
            if saved.request then
                local status, detail = lf.people.spawnStatus(saved.request)
                if status ~= "failed" or detail == "spawn_not_found" or detail == "api_unavailable" then return end
            end
            local request, refusal = lf.people.spawn {
                key = survivor.key,
                how = "walk_in",
                recruited = false,
                stayGameHours = 48,
                at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = math.floor(player:getZ()) },
                identity = {
                    forename = forename, surname = surname,
                    gender = survivor.gender, background = survivor.background,
                },
                skills = survivor.skills,
                canRecruit = canRecruit,
            }
            -- Keep the request number. It is saved, so a load can't bring a second Sarah.
            if request then
                saved.request = request
            else
                print("[" .. info.name .. "] " .. forename .. " can't come: " .. tostring(refusal))
            end
        end)
        open = ok == true
        return open, why
    end

    return { defineSurvivor = defineSurvivor }
end
