-- SPDX-License-Identifier: MIT
-- Exact encounter attribution is saved separately from personality and jobs.
local SC = LivingFellows
local Folk = {}
SC.FolkIdentity = Folk

local memberProfiles = {
    tupelo_boys = { ["member-2"] = true },
    rosewood_auxiliary = { ["member-3"] = true },
    crabtree_sheep_farm = { ["member-1"] = true, ["member-2"] = true },
}

local sleeperId = "sleeping_it_off"
local sleeperVariants = {
    [3100212] = "darla_jo",
    [3100213] = "kenny_hoskins",
}

local function isSleeperVariant(folk)
    return folk == sleeperId .. "/darla_jo" or folk == sleeperId .. "/kenny_hoskins"
end

local savedFacts = {
    duelist_clem_sutter = { "clem_lost_duel", "clem_gear_claimed" },
    doctor_pest = { "feud_settled" },
    bluegrass_bolt = { "feud_settled" },
}
local animalsByFolk = {
    duchess_hollis_burkett = { "duchess" },
    milli_tea_and_trouble = { "dumpling", "bandit" },
}
local rivalOf = { doctor_pest = "bluegrass_bolt", bluegrass_bolt = "doctor_pest" }
-- How somebody fights when they come along, where that isn't the team's way.
local doctrines = { jogger_denny_ruckle = "stealth" }
-- Who never raises a hand against the player, whatever the player does.
local gentle = { jogger_denny_ruckle = true }
local observations = setmetatable({}, { __mode = "k" })

function Folk.known(folk)
    if type(folk) ~= "string" or #folk > 128 then return false end
    local id, member = folk:match("^([%w_]+)/([%w_%-]+)$")
    if not id then id = folk:match("^([%w_]+)$") end
    if not id and SC.StableValue and SC.StableValue.isAddonKind(folk) then id = folk end
    local definition = id and SC.Oddballs and SC.Oddballs.definition
        and SC.Oddballs.definition(id)
    if not definition or definition.recruitment ~= true then return false end
    if id == sleeperId then return member == nil or isSleeperVariant(folk) end
    local members = memberProfiles[id]
    if members then return members[member] == true end
    return member == nil
end

function Folk.doctrine(folk)
    return Folk.known(folk) and doctrines[folk] or nil
end

function Folk.neverHitsBack(folk)
    return Folk.known(folk) and gentle[folk] == true
end

-- Version 0.27.141 saved the encounter without distinguishing its two actors.
function Folk.canUpgrade(previous, folk)
    return previous == sleeperId and isSleeperVariant(folk)
end

-- Keep bounded opaque keys from newer saves. Only known() licenses their use.
function Folk.savedId(value)
    if type(value) == "string" and #value > 0 and #value <= 128
        and not value:find("[%c]") then return value end
end

local styles = { brave = true, caring = true, cautious = true, practical = true }

function Folk.savedFacts(folk, facts)
    if type(facts) ~= "table" then return nil end
    if SC.StableValue and SC.StableValue.isAddonKind(folk) and styles[facts.voice] then
        return { voice = facts.voice }
    end
    local keys = savedFacts[folk]
    if not keys then return nil end
    local result
    for _, key in ipairs(keys) do
        if type(facts[key]) == "boolean" then
            result = result or {}
            result[key] = facts[key]
        end
    end
    return result
end

-- Keep the saved translation metadata even when there is no registered add-on
-- or active catalog entry for a prior companion.
function Folk.savedNameText(value)
    if type(value) ~= "table" or not SC.StableValue or not SC.StableValue.addonTextKey then return nil end
    local forename = SC.StableValue.addonTextKey(value.forename)
    local surname = SC.StableValue.addonTextKey(value.surname)
    if not forename and not surname then return nil end
    return {
        forename = forename and { translate = forename } or nil,
        surname = surname and { translate = surname } or nil,
    }
end

local renderedNames = setmetatable({}, { __mode = "k" })

function Folk.nameParts(identity, locale)
    if type(identity) ~= "table" then return nil, nil end
    local first, last = identity.forename, identity.surname
    local text, translator = identity.nameText, SC.AddonText
    if type(text) ~= "table" or not translator then return first, last end
    -- The world and map passes share a locale read for the whole roster.
    local cached = locale and renderedNames[identity]
    if cached and cached.locale == locale and cached.text == text then return cached.first, cached.last end
    first = translator.resolve(text.forename, 48) or first
    last = translator.resolve(text.surname, 48) or last
    if locale then renderedNames[identity] = { locale = locale, text = text, first = first, last = last } end
    return first, last
end

local function memberFor(group, key)
    for _, member in ipairs(group.members or {}) do
        if member.key == key then return member end
    end
end

function Folk.fromGroup(group, member)
    local story = group and group.oddball
    if type(story) ~= "table" or type(story.id) ~= "string"
        or type(member) ~= "table" or type(member.key) ~= "string"
        or memberFor(group, member.key) ~= member then return nil end
    local folk = story.id
    if memberProfiles[folk] then
        folk = folk .. "/" .. member.key
    elseif member.key ~= "member-1" then
        return nil
    elseif folk == sleeperId then
        -- Read the authored faction identity, independent of the display name.
        local identity = member.identity
        local variant = type(identity) == "table" and sleeperVariants[tonumber(identity.visualSeed)]
        if variant then folk = folk .. "/" .. variant end
    end
    if not Folk.known(folk) then return nil end
    return folk
end

function Folk.snapshot(group, folk)
    local story = group and group.oddball
    if type(story) ~= "table" or story.id ~= folk then return nil end
    if SC.StableValue and SC.StableValue.isAddonKind(folk) then
        local definition = SC.Oddballs and SC.Oddballs.definition(folk)
        return definition and Folk.savedFacts(folk, { voice = definition.recruitedVoice }) or nil
    elseif folk == "duelist_clem_sutter" then
        return Folk.savedFacts(folk, {
            clem_lost_duel = story.duelEnded == true
                and story.duelResult == "clem_wounded" or nil,
            clem_gear_claimed = story.hatClaimed == true and story.gunClaimed == true or nil,
        })
    elseif rivalOf[folk] then
        return Folk.savedFacts(folk, {
            feud_settled = (story.stage == "mediated" or story.stage == "victory") and true or nil,
        })
    end
end

-- The persistent preference remains available when its add-on is removed.
function Folk.recruitedVoice(state)
    if state.recruited ~= true or state.factionId ~= nil then return nil end
    local facts = state.folkFacts
    if type(facts) == "table" and styles[facts.voice]
        and SC.StableValue and SC.StableValue.isAddonKind(state.folk) then return facts.voice end
end

-- A completed trial clears the faction member's live ID. Trust both saved
-- sides of the transition before attaching a profile to a roster actor.
local function recruitedMember(group)
    local recruitment = group and group.recruitment
    if type(recruitment) ~= "table" then return nil end
    local member = memberFor(group, recruitment.candidateKey)
    if not member or member.alive == false then return nil end
    local id
    if recruitment.status == "joined" and member.departed == true then
        id = member.departedActorId
        if id ~= recruitment.joinedActorId then return nil end
    elseif recruitment.status == "trial" and member.away == "recruitment_trial" then
        id = member.actorId
        if id ~= recruitment.actorId then return nil end
    end
    if type(id) == "string" and id ~= "" then return member, id end
end

local function liveRegistryRecord(id)
    local record = id and SC.Registry and SC.Registry.byId and SC.Registry.byId(id)
    if record and record.id == id and record.actor then
        local utility = SC.GameplayUtil
        if not utility.isDead(record.actor) then return record end
    end
end

local function observeRival(group, folk, facts)
    local rivalId = group.oddball.rivalGroupId
    local other = rivalId and SC.Factions and SC.Factions.group and SC.Factions.group(rivalId)
    if not other or not other.oddball or other.oddball.id ~= rivalOf[folk]
        or other.oddball.rivalGroupId ~= group.id then return end
    local member = memberFor(other, "member-1")
    if not member or member.alive == false then return end
    local joinedMember, joinedId = recruitedMember(other)
    local record = liveRegistryRecord(joinedId or member.actorId)
    if not record then return end
    facts.rival_alive = true
    if joinedMember == member and record.recruited == true and other.recruitment.status == "joined" then
        facts.rival_joined = true
    end
end

local function observeClock(facts)
    if type(getGameTime) ~= "function" then return end
    local clock = getGameTime()
    local hour, read = SC.GameplayUtil.call(clock, "getTimeOfDay")
    if read and type(hour) == "number" then
        facts.noon = hour >= 12 and hour < 13
        facts.four_pm = hour >= 16 and hour < 17
    end
end

local function cacheFacts(group, actor, folk, current)
    local facts = Folk.snapshot(group, folk) or {}
    local utility = SC.GameplayUtil
    if animalsByFolk[folk] and SC.OddballAnimals and SC.OddballAnimals.status then
        for slot, name in ipairs(animalsByFolk[folk]) do
            local status, animal = SC.OddballAnimals.status(group, slot)
            if status == "alive" and animal and utility.distance(actor, animal) <= 12 then
                facts[name .. "_alive"] = true
            elseif status == "dead" then
                facts[name .. "_dead"] = true
            end
        end
    elseif folk == "morton_buster" and SC.OddballMorton and SC.OddballMorton.busterVoiceStatus then
        local held = SC.OddballMorton.busterVoiceStatus(group, actor)
        if held ~= nil then facts[held and "buster_held" or "buster_missing"] = true end
    elseif rivalOf[folk] then
        observeRival(group, folk, facts)
    end
    if folk == "duelist_clem_sutter" or folk == "milli_tea_and_trouble" then observeClock(facts) end
    observations[actor] = { folk = folk, facts = facts, at = current or utility.nowMs() }
end

function Folk.observeCandidate(group, member, actor)
    local folk = Folk.fromGroup(group, member)
    if folk and actor then cacheFacts(group, actor, folk) end
    return folk
end

-- Called from the existing bounded group pulse, including retired story rows.
-- Completed deaths never donate their voice to a substitute actor.
function Folk.observeRecruited(group, current)
    local member, id = recruitedMember(group)
    local record = liveRegistryRecord(id)
    if not record or record.recruited ~= true or record.factionId ~= nil
        or not SC.Commands or not SC.Commands.peek then return end
    local folk = Folk.fromGroup(group, member)
    if not folk then return end
    local state = SC.Commands.peek(record.actor)
    if state and (state.folk == nil or Folk.canUpgrade(state.folk, folk))
        and SC.Commands.rememberFolk then
        if not SC.Commands.rememberFolk(record.actor, folk, Folk.snapshot(group, folk)) then return end
        state = SC.Commands.peek(record.actor)
    end
    if state and state.folk == folk then cacheFacts(group, record.actor, folk, current) end
end

-- Speech only reads already-cached live facts. A stale or absent observation
-- suppresses conditional lines instead of inventing a missing/dead outcome.
function Folk.evidence(actor, state, override)
    if type(state) ~= "table" then state = {} end
    local folk = override or state.folk
    if not Folk.known(folk) then return {} end
    local facts = state.folk == folk and Folk.savedFacts(folk, state.folkFacts) or {}
    facts = facts or {}
    local current = observations[actor]
    if current and current.folk == folk then
        local age = SC.GameplayUtil.nowMs() - current.at
        if age >= 0 and age <= 3000 then
            for key, value in pairs(current.facts) do facts[key] = value end
        end
    end
    return facts
end

SC.provideRole("survivorIdentity", "FolkIdentity")

return Folk
