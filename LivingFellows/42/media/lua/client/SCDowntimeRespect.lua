-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Study = assert(SC.DowntimeStudy)
local function U() return SC.GameplayUtil end

-- ---------------------------------------------------------------------------
-- Paying respects
-- ---------------------------------------------------------------------------
-- Now and then a companion stops by a body, not to study it but to give it a
-- moment: a few quiet words, and sometimes a keepsake noticed and left where
-- it lies. Caring minds stop most, and more often right after a hard fight;
-- a frayed nerve never does. A body gets one moment from the party, studied
-- or respected, and nothing on it is touched. The pose is the study crouch.

local Respect = { lastPartyAt = -math.huge, MARKER = "LF_Respected" }
SC.DowntimeRespect = Respect

Respect.VOICE_SCALE = { caring = 2.5, practical = 1, brave = 0.8, cautious = 0.6 }

local RESPECT_POOLS = {
    ["respects.gesture"] = {
        common = {
            "Hold up a second.",
            "Give me a moment here.",
            "Just a second. Won't take long.",
            "Wait. Not this one. Not like this.",
            "One moment. For them.",
            "Hang on. This one deserves a second.",
            "Let me do this properly.",
        },
        brave = { "Stand easy. This one gets a moment." },
        cautious = { "It's down. It's really down. Okay. A moment, then." },
        caring = { "Wait. Nobody should just be left like this." },
        practical = { "Ten seconds. Then we move." },
    },
    ["respects.act"] = {
        common = {
            "Rest now. You don't have to walk anymore.",
            "Whoever you were, you're off shift.",
            "Sorry it went this way, friend.",
            "Nobody's going to make you get up again.",
            "You fought it as long as you could. I'd bet on it.",
            "There. That's all anybody can do now.",
            "You can stop now. It's over.",
            "Whoever you were waiting for, I hope they made it.",
            "No more walking. No more hunger. Just rest.",
        },
        brave = { "You went down swinging. I hope." },
        cautious = { "Stay down. Please. For both of us." },
        caring = { "I'm sorry. I'm so sorry. Somebody should say it.",
            "Somebody missed you. I'm sure of it." },
        practical = { "Done now. That's something." },
    },
    -- %1 is the keepsake's name, lowercase.
    ["respects.memento"] = {
        common = {
            "Their %1. That stays. It's theirs.",
            "Look. Their %1. Somebody loved this one. Leave it be.",
            "Kept their %1 all the way to the end. I'm not taking that.",
            "Their %1. Some things you keep to the very end.",
            "Their %1. I won't take it. It's the last thing that's theirs.",
            "Their %1. Somebody out there would know that. Maybe still misses them.",
        },
        caring = { "Their %1. Whoever gave them that, I hope they got out." },
    },
    ["respects.reaction"] = {
        common = {
            "...Yeah. Rest easy.",
            "Amen. Or whatever fits.",
            "Nice words. They'd have liked that.",
            "That was decent of you.",
            "Rest easy, whoever you were.",
            "Yeah. Somebody should.",
        },
        brave = { "Good. Now let's make sure it doesn't happen to us." },
        cautious = { "That was nice. Can we go now? That was nice." },
        caring = { "Thank you for doing that." },
        practical = { "Right. Moving on." },
    },
}

Respect.POOLS = RESPECT_POOLS

function Respect.register()
    if not SC.Dialogue or type(SC.Dialogue.define) ~= "function" then return false end
    if type(SC.Dialogue.has) == "function" and SC.Dialogue.has("respects.act") then return true end
    for topic, pool in pairs(RESPECT_POOLS) do SC.Dialogue.define(topic, pool, "DowntimeRespect") end
    return true
end

-- Chance per roll window, by temperament; doubled just after a fight ends.
function Respect.chance(commands, current)
    local utility = U()
    commands = type(commands) == "table" and commands or {}
    if (tonumber(commands.stress) or 0) >= (utility.config("respectStressLimit")) then
        return 0
    end
    local profile = type(commands.personalityProfile) == "table" and commands.personalityProfile or {}
    local voice = SC.Personality and type(SC.Personality.voice) == "function"
        and SC.Personality.voice(profile) or "practical"
    local chance = (utility.config("respectChancePercent"))
        * (Respect.VOICE_SCALE[voice] or 1)
    local ended = SC.Tales and type(SC.Tales.lastEpisodeEndedAt) == "function"
        and tonumber(SC.Tales.lastEpisodeEndedAt()) or nil
    if ended and current >= ended
        and current - ended <= (utility.config("respectAfterFightMs")) then
        chance = chance * 2
    end
    return math.max(0, math.min(100, chance))
end

-- A keepsake on the body, by name. Read-only and bounded; it stays there.
function Respect.memento(body)
    local utility = U()
    local container = utility.call(body, "getContainer")
    if container == nil then return nil end
    for _, item in ipairs(utility.inventoryItems(container, 20)) do
        local category = utility.call(item, "getDisplayCategory")
        if utility.call(item, "isMemento") == true
            or string.lower(tostring(category or "")) == "memento" then
            local name = utility.call(item, "getDisplayName")
            if type(name) == "string" and name ~= "" then
                return utility.itemPhrase(string.sub(name, 1, 40), true)
            end
        end
    end
    return nil
end

function Respect.activity(actor, commands, state, current)
    local utility = U()
    if current - (state.safeSince or current) < (utility.config("downtimeStudySafeMs")) then
        return nil
    end
    if current - (tonumber(state.respectedAt) or -math.huge)
            < (utility.config("respectActorCooldownMs"))
        or current - Respect.lastPartyAt < (utility.config("respectPartyCooldownMs")) then
        return nil
    end
    local window = math.max(10000, utility.config("downtimeStudyRollWindowMs"))
    local roll = Study.hash(tostring(utility.idOf(actor)) .. ":respect:"
        .. tostring(math.floor(current / window))) % 100
    if roll >= Respect.chance(commands, current) then return nil end
    local body, square = Study.nearbyBody(actor)
    if not body then return nil end
    return {
        kind = "pay_respects", score = 20, object = body, square = square,
        fact = { activity = "pay_respects" },
    }
end

function Respect.lines(body)
    Respect.register()
    local lines = { { topic = "respects.gesture" }, { topic = "respects.act" } }
    local memento = Respect.memento(body)
    if memento then lines[#lines + 1] = { topic = "respects.memento", arguments = { memento } } end
    return lines
end

-- Like a study, the start claims both cooldowns.
function Respect.prepare(actor, activity, commands, state, now)
    activity.lines = Respect.lines(activity.object)
    activity.nextLineAt = 0
    state.respectedAt = now
    Respect.lastPartyAt = now
end

-- Sometimes a calm companion standing by says something back.
function Respect.react(actor, now)
    local utility = U()
    if Study.hash(tostring(utility.idOf(actor)) .. ":react:" .. tostring(now)) % 100
        >= (utility.config("respectReactionPercent")) then
        return nil
    end
    local owner = SC.Banter
    if type(owner) ~= "table" or type(owner.availableSpeaker) ~= "function"
        or not SC.Registry or not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then
        return nil
    end
    local radius = utility.config("respectReactionRadius")
    for _, record in ipairs(SC.Registry.records()) do
        if record.actor ~= actor and owner.availableSpeaker(record, actor, now, radius) then
            local spoken = SC.Dialogue.say(record.actor, "respects.reaction", nil, nil, {
                recentLimit = 6, salt = "respects.reaction:" .. tostring(now),
            })
            return spoken == true and record.actor or nil
        end
    end
    return nil
end

function Respect.finish(actor, activity, now)
    local data = U().modData(activity.object)
    if type(data) == "table" then data[Respect.MARKER] = true end
    if type(activity.lines) == "table" and #activity.lines > 0 then
        activity.nextLineAt = 0
        Study.speakNext(actor, activity, now)
    end
    return Respect.react(actor, now)
end

return Respect
