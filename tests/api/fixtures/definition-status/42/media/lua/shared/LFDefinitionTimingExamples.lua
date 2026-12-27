-- SPDX-License-Identifier: MIT
-- The timing guide's blocks are checked byte for byte and executed by the API harnesses.
local function checkDefinitions(lf, report)
    return lf.events.on("game.ready", function()
        for _, row in ipairs(lf.definitions.list()) do
            if row.state ~= "ready" or row.reason then report(row) end
        end
    end)
end

local function startWalk(lf, id, point, story, report)
    local handle, reason = lf.companions.moveTo(id, point, function(result)
        local outcome = lf.companions.moveStatus(result.handle)
        if story.stage == "walking" then
            story.stage = outcome == "arrived" and "met" or "waiting"
        end
        report(outcome, story.stage)
    end)
    if not handle then return nil, reason end
    story.stage = "walking"
    local function stop()
        story.stage = "waiting"
        return lf.companions.stopMove(handle)
    end
    return handle, stop
end

local function recover(lf, id, moveHandle, exchange)
    local move = moveHandle and lf.companions.moveStatus(moveHandle)
    if not exchange then return move end
    local state = lf.inventory.status(exchange.receipt)
    if state == "committed" or state == "rolled_back" then
        local receipt, reason = lf.inventory.exchange(id, exchange)
        return move, receipt, reason
    end
    return move, nil, state
end

LFDefinitionTimingExamples = { checkDefinitions = checkDefinitions, startWalk = startWalk, recover = recover }
