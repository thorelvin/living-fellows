-- SPDX-License-Identifier: MIT
-- Load before Banter and Scenes so the stock Kahlua runner can wrap the locals.
SC_TEST_LOCAL_CAPTURES = {
    ["SCBanter.lua"] = "greetingPulse sceneStartPulse campConversationPulse",
    ["SCScenes.lua"] = "tryOrdinary",
}
SC_TEST_LOCAL_WRAPPERS = {
    ["SCBanter.lua"] = "freeSurvivor beginExchange",
    ["SCScenes.lua"] = "together start",
}
SC_TEST_BANTER_COST = { scenes = false, greeting = false }

local function actorId(actor)
    return actor and actor.id or "-"
end

function SC_TEST_BANTER_EVENT(...)
    local fields = {}
    for index = 1, select("#", ...) do
        fields[index] = tostring((select(index, ...)))
    end
    local events = SC_TEST_BANTER_PROBE.events
    events[#events + 1] = table.concat(fields, ",")
end

local wrappers = {
    freeSurvivor = function(original)
        return function(record, ...)
            local probe = SC_TEST_BANTER_PROBE
            probe.freeCalls = probe.freeCalls + 1
            probe.freeByRecord[record] = (probe.freeByRecord[record] or 0) + 1
            return original(record, ...)
        end
    end,
    together = function(original)
        return function(...)
            local probe = SC_TEST_BANTER_PROBE
            probe.togetherCalls = probe.togetherCalls + 1
            return original(...)
        end
    end,
    beginExchange = function(original)
        return function(first, second, openTopic, replyTopic, ...)
            SC_TEST_BANTER_EVENT("beginExchange", actorId(first), actorId(second), openTopic, replyTopic)
            return original(first, second, openTopic, replyTopic, ...)
        end
    end,
    start = function(original)
        return function(first, second, third, card, ...)
            SC_TEST_BANTER_EVENT("start", actorId(first.actor), actorId(second and second.actor),
                actorId(third and third.actor), card.open.topic)
            return original(first, second, third, card, ...)
        end
    end,
}
function SC_TEST_WRAP_LOCAL(_, name, original)
    assert(type(original) == "function", "banter fixture expected a lexical function for " .. name)
    return assert(wrappers[name], name)(original)
end