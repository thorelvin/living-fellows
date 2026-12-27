-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end

SC.Journal = SC.Journal or {}
local Journal = SC.Journal

local function U()
    return SC.GameplayUtil
end

local function copyMap(source)
    local result = {}
    local count = 0
    if type(source) == "table" then
        for key, value in pairs(source) do
            if type(key) == "string" and (type(value) == "string" or type(value) == "number"
                or type(value) == "boolean") then
                result[key] = value
                count = count + 1
                if count >= 32 then break end
            end
        end
    end
    return result
end

local function profileLabel(archetype)
    local fallback = ({ brave = "Brave", cautious = "Cautious", caring = "Caring", practical = "Practical" })[archetype]
        or "Practical"
    return U().text("UI_SC_Personality_" .. tostring(archetype or "practical"), fallback)
end

-- A recruited Strange Folk tells their own story in Talk. The Journal shows
-- those same words, the way they talk and the work they name. Their rolled
-- profession and personality numbers still set skills and decisions.
local function folkKit(state)
    local identity = SC.FolkIdentity
    if type(state.folk) ~= "string" or not identity or type(identity.known) ~= "function"
        or not identity.known(state.folk) or type(SC.FolkVoiceLines) ~= "table" then return nil end
    local kit = SC.FolkVoiceLines[state.folk]
    return type(kit) == "table" and type(kit.background) == "table" and kit or nil
end

-- The reveal's first line that needs no live evidence, as they say it.
local function spokenLine(pool)
    for _, line in ipairs(type(pool) == "table" and pool or {}) do
        local text = line
        if type(line) == "table" then
            text = not line.requires and not line.forbids
                and (U().config("profanityEnabled") == false and line.clean or line[1]) or nil
        end
        if type(text) == "string" and text ~= "" then
            return "\"" .. (string.gsub(text, "^Morton: ", "")) .. "\""
        end
    end
end

local function backgroundRows(state, kit)
    local rows = {}
    local revealed = math.max(0, math.floor(tonumber(type(state.reveals) == "table"
        and state.reveals.background or 0) or 0))
    local background = type(state.background) == "table" and state.background or {}
    local fields = {
        { id = "occupation", label = "UI_SC_Journal_Occupation" },
        { id = "history", label = "UI_SC_Journal_History" },
        { id = "home", label = "UI_SC_Journal_Home" },
        { id = "value", label = "UI_SC_Journal_Value" },
        { id = "fear", label = "UI_SC_Journal_Fear" },
        { id = "habit", label = "UI_SC_Journal_Habit" },
    }
    for index, field in ipairs(fields) do
        local spoken = kit and index <= revealed and spokenLine(kit.background[index])
        if spoken then
            rows[#rows + 1] = {
                key = field.id,
                label = U().text(field.label, field.id),
                value = spoken,
                spoken = true,
            }
        elseif not kit and index <= revealed and type(background[field.id]) == "string" then
            local value = background[field.id]
            if field.id == "occupation" and SC.Background
                and type(SC.Background.professionLabel) == "function" then
                value = SC.Background.professionLabel(background)
            elseif field.id == "history" and SC.Background
                and type(SC.Background.historyText) == "function" then
                value = SC.Background.historyText(background)
            end
            rows[#rows + 1] = {
                key = field.id,
                label = U().text(field.label, field.id),
                value = value,
            }
        end
    end
    return rows
end

local function timeline(state, forReasons)
    local result = {}
    local memories = type(state.memories) == "table" and state.memories or {}
    local maximum = U().config("maxJournalMemories")
    local remaining = maximum
    for index = #memories, 1, -1 do
        if remaining <= 0 then break end
        local memory = memories[index]
        local story = type(memory) == "table" and memory.kind == "addon_story"
        local include = not (forReasons and story)
        if include then remaining = remaining - 1 end
        local textValue = include and type(memory) == "table" and (SC.Relationship
            and type(SC.Relationship.memoryText) == "function"
            and SC.Relationship.memoryText(memory) or tostring(memory.kind or "memory"))
        -- Back-to-back memories that read the same are one line, newest kept.
        if textValue and not (result[#result] and result[#result].text == textValue) then
            result[#result + 1] = {
                kind = tostring(memory.kind or "memory"),
                text = textValue,
                at = math.max(0, tonumber(memory.at) or 0),
                objectiveKind = type(memory.objectiveKind) == "string" and memory.objectiveKind or nil,
            }
        end
    end
    return result
end

local function reasons(state, memories)
    local result = {}
    for index = 1, math.min(3, #memories) do
        if memories[index].kind == "addon_story" then
            memories = timeline(state, true)
            break
        end
    end
    for index = 1, math.min(3, #memories) do result[#result + 1] = memories[index].text end
    if #result == 0 and (tonumber(state.timeTogetherMs) or 0) > 0 then
        result[1] = U().text("UI_SC_Journal_Reason_Time", "You have survived together for a while.")
    end
    return result
end

function Journal.build(actor, state, description)
    state = type(state) == "table" and state or {}
    description = type(description) == "table" and description or {}
    local profile = type(state.personalityProfile) == "table" and state.personalityProfile or {}
    local kit = folkKit(state)
    local memories = timeline(state)
    local objective = SC.Objectives and type(SC.Objectives.describe) == "function"
        and SC.Objectives.describe(state.objectives) or { known = false, status = "none", progress = 0 }
    local possessions = type(state.possessions) == "table" and state.possessions or {}
    local keepsakeRevealed = type(state.reveals) == "table" and state.reveals.keepsake == true
    local keepsake = SC.PersonalItems and type(SC.PersonalItems.description) == "function"
        and SC.PersonalItems.description(possessions, keepsakeRevealed)
        or { known = false, status = "unknown", kind = "private" }
    local ritual = SC.Quirks and type(SC.Quirks.describe) == "function"
        and SC.Quirks.describe(state.ritual)
        or { known = false, id = nil, stage = nil, completions = 0 }
    return {
        version = 1,
        name = description.name or (actor and U().nameOf(actor)) or U().text("UI_SC_UnknownCompanion", "Unknown companion"),
        profile = {
            archetype = profile.archetype or state.personality or "practical",
            label = profileLabel(kit and type(kit.voice) == "string" and kit.voice
                or profile.archetype or state.personality),
            courage = math.max(0, math.min(100, tonumber(profile.courage) or 50)),
            caution = math.max(0, math.min(100, tonumber(profile.caution) or 50)),
            compassion = math.max(0, math.min(100, tonumber(profile.compassion) or 50)),
            practicality = math.max(0, math.min(100, tonumber(profile.practicality) or 50)),
        },
        backgroundProfile = {
            profession = kit and type(kit.occupation) == "string" and kit.occupation
                or SC.Background and SC.Background.professionLabel
                and SC.Background.professionLabel(state.background) or "Unknown",
            aptitude = SC.Background and SC.Background.aptitudeLabel
                and SC.Background.aptitudeLabel(state.background) or "Adaptable",
            preferredRole = SC.Background and SC.Background.preferredRole
                and SC.Background.preferredRole(state.background) or "generalist",
        },
        background = backgroundRows(state, kit),
        relationship = {
            tier = description.relationshipTier or (SC.Relationship and SC.Relationship.tier(state)) or "cautious",
            mood = description.mood or (SC.Relationship and SC.Relationship.mood(state)) or "steady",
            trust = tonumber(state.trust) or 0,
            bond = tonumber(state.bond) or 0,
            morale = tonumber(state.morale) or 55,
            stress = tonumber(state.stress) or 12,
            reasons = reasons(state, memories),
        },
        objective = objective,
        keepsake = keepsake,
        ritual = ritual,
        memories = memories,
        care = copyMap(state.care),
        timeTogetherHours = math.floor(((tonumber(state.timeTogetherMs) or 0) / 3600000) * 10) / 10,
    }
end

return Journal
