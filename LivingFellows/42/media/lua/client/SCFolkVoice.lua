-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local FolkVoice = {}
SC.FolkVoice = FolkVoice

local recruitmentTopics = {
    ["faction.recruit.candidate"] = true,
    ["faction.recruit.trial"] = true,
    ["faction.recruit.return"] = true,
    ["faction.recruit.join"] = true,
    ["faction.recruit.more_time"] = true,
}
local terminalTopics = {
    ["lastwords.zombies"] = true,
    ["lastwords.health"] = true,
    ["lastwords.turning"] = true,
}
local personalTopics = {
    ["status.ready"] = true,
    ["opinion.general"] = true,
    ["opinion.camp"] = true,
    ["relationship.cautious"] = true,
    ["relationship.ally"] = true,
    ["relationship.trusted"] = true,
    ["relationship.close"] = true,
    ["relationship.family"] = true,
    ["encourage.accept"] = true,
    ["praise.accept"] = true,
}
local blendedTopics = {
    ["banter.routine"] = true,
    ["banter.follow"] = true,
}

local function profile(state, override)
    local folk = override or state and state.folk
    local identity = SC.FolkIdentity
    if folk and identity and identity.known(folk) and SC.FolkVoiceLines then
        return SC.FolkVoiceLines[folk], folk
    end
end

local function matches(line, evidence)
    for _, fact in ipairs(line.requires or {}) do
        if evidence[fact] ~= true then return false end
    end
    for _, fact in ipairs(line.forbids or {}) do
        if evidence[fact] ~= false then return false end
    end
    return true
end

local function evidenced(actor, state, source, folk)
    if not source then return nil end
    local eligible, evidence = {}, nil
    for _, line in ipairs(source) do
        if type(line) == "table" and (line.requires or line.forbids) and not evidence then
            evidence = SC.FolkIdentity.evidence(actor, state, folk) or {}
        end
        if type(line) ~= "table" then
            eligible[#eligible + 1] = line
        elseif matches(line, evidence) then
            eligible[#eligible + 1] = line.clean and line or { line[1], clean = line[1],
                after_day = line.after_day, tier = line.tier }
        end
    end
    return eligible
end

function FolkVoice.pools(actor, state, topic, options)
    if options and options.packetReceipts then return nil end
    if terminalTopics[topic] and SC.FolkFarewells then
        local lines = SC.FolkFarewells.lastWords(state)
        if lines then
            local kit, folk = profile(state)
            return lines, folk, kit and kit.voice
        end
        return nil
    end
    local recruitment = recruitmentTopics[topic]
    if not recruitment and not personalTopics[topic] and not blendedTopics[topic] then return nil end
    local kit, folk = profile(state, recruitment and options and options.folk or nil)
    if kit then
        local lines = evidenced(actor, state, kit.topics[topic], folk)
        if topic == "banter.routine" and options and options.folkTable and kit.tableTea then
            for _, line in ipairs(kit.tableTea) do lines[#lines + 1] = line end
        end
        return lines, folk, kit.voice, blendedTopics[topic] == true
    end
end

function FolkVoice.background(actor, state, index)
    local kit, folk = profile(state)
    if kit then return evidenced(actor, state, kit.background[index], folk), folk end
end

function FolkVoice.deep(actor, state, index)
    local kit, folk = profile(state)
    if kit then return evidenced(actor, state, kit.deep[index], folk), folk end
end

return FolkVoice
