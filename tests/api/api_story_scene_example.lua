-- SPDX-License-Identifier: MIT
-- This function appears in docs/api/people.md.
local gateBeats = {
    { who = "jack", say = "You left the gate open." },
    { who = "maria", say = "Then we'd better close it." },
}

local function playGateScene(lf, jack, maria, from, report)
    return lf.people.playScene({ people = { jack = jack, maria = maria }, beats = gateBeats, from = from },
        function(result)
            report(result.outcome, result.beat + 1, result.reason)
        end)
end

LFTestPlayGateScene = playGateScene
