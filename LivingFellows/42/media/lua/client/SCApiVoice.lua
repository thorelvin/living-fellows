-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Host = SC.ApiHost
local minimumIntervalMs = 30000
local argumentLimits = { depth = 0, entries = 17, stringBytes = 189 }
local speechReasons = {
    speaker_asleep = "speech_unavailable",
    dialogue_argument_missing = "voice_arguments_invalid",
    dialogue_pool_empty = "voice_topic_unavailable",
    dialogue_recent_exhausted = "voice_topic_unavailable",
    dialogue_saved_recent_exhausted = "voice_topic_unavailable",
}

local function copyArguments(arguments)
    if arguments == nil then return {} end
    if type(arguments) ~= "table" then return nil end
    local copy = Host.copyData(arguments, argumentLimits)
    if not copy then return nil end
    local count = 0
    for key in pairs(copy) do
        if type(key) ~= "number" or key < 1 or key > 16 or key % 1 ~= 0 then return nil end
        count = count + 1
    end
    for index = 1, count do
        if copy[index] == nil then return nil end
    end
    return copy
end

function Host.sayVoice(record, companionId, topic, arguments)
    if not Host.publicVoiceTopic(topic)
        and not (type(topic) == "string" and record.voiceOwned and record.voiceOwned[topic]) then
        return false, "voice_topic_not_public"
    end
    local subject = SC.Registry and SC.Registry.byId(companionId)
    local escorted = subject and SC.PeopleEscort and SC.PeopleEscort.isEscorted(subject)
    local actor = subject and subject.recruited == true and not escorted and subject.actor
    if not actor or SC.GameplayUtil.isDead(actor) then return false, "companion_not_found" end
    local dialogue, banter = SC.Dialogue, SC.Banter
    if not dialogue or not dialogue.has(topic) then return false, "voice_topic_unavailable" end
    local args = copyArguments(arguments)
    if not args then return false, "voice_arguments_invalid" end

    local now = SC.GameplayUtil.nowMs()
    if record.voiceLastSpokenAt and now - record.voiceLastSpokenAt < minimumIntervalMs then
        return false, "speech_cooldown"
    end
    if not banter or not banter.budgetAllows(now) then return false, "speech_limit_reached" end
    local spoken, reason = dialogue.say(actor, topic, nil, args)
    if not spoken then return false, speechReasons[reason] or "speech_unavailable" end
    banter.spendBudget(now)
    record.voiceLastSpokenAt = now
    return true
end

Host.onDisable("voice", function(record)
    if SC.Dialogue then SC.Dialogue.removeAddonVoice(record.id) end
    record.voiceOwned = nil
end)

Host.bindAtSeal("voice", function(record, summary)
    local pending = record.voicePending
    if not pending then return true end
    record.voicePending = nil
    local dialogue = SC.Dialogue
    if not dialogue then
        Host.disable(record, "voice", "speech_unavailable")
        return false
    end
    local count, owned = 0, {}
    for _, request in ipairs(pending.requests) do
        local operation = request.kind == "define" and dialogue.define or dialogue.extend
        local accepted, reason = operation(request.topic, request.lines, record.id)
        if not accepted then
            local refusal = Host.voiceRegistrationReason(reason) or "voice_unavailable"
            Host.reportDefinition(record, request, false, refusal, "lines")
            Host.disable(record, "voice", refusal)
            return false
        end
        Host.reportDefinition(record, request, true)
        if request.kind == "define" then owned[request.topic] = true end
        count = count + request.count
    end
    record.voiceOwned = owned
    summary.lines = summary.lines + count
    return true
end)
