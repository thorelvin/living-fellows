-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.FolkExchange = SC.FolkExchange or {}
local Exchange = SC.FolkExchange

function Exchange.blocked(group)
    return group ~= nil and SC.Trade ~= nil and SC.Trade.hasPendingFaction(group.id)
end

function Exchange.settled(group, actor, player)
    if not Exchange.blocked(group) then return true end
    if actor ~= nil and player ~= nil then
        SC.Trade.recoverPending(player, SC.GameplayUtil.config("tradeRecoveryPerPulse"))
    end
    return not Exchange.blocked(group)
end

function Exchange.run(group, actor, player, result, speak)
    local story = group and group.oddball
    if type(story) ~= "table" or actor == nil or player == nil then
        return false, "folk_choice_unavailable"
    end
    if not Exchange.settled(group, actor, player) then return false, "trade_recovery_pending" end

    local finalize
    if result.say ~= nil then
        if type(speak) ~= "function" then return false, "folk_choice_speech_unavailable" end
        finalize = function()
            local called, accepted = pcall(speak)
            if not called then return false, "folk_choice_speech_exception:" .. tostring(accepted) end
            if accepted ~= true then return false, "folk_choice_speech_refused" end
            return true
        end
    end

    local ask, give = result.ask or {}, result.give or {}
    local accepted, reason
    if #ask > 0 or #give > 0 then
        local trade = SC.Trade
        if not trade then return false, "folk_choice_trade_unavailable" end
        accepted, reason = trade.exchangeFolk(group, actor, player, ask, give, finalize)
    elseif finalize then
        accepted, reason = finalize()
    else
        accepted = true
    end
    if not accepted then return false, reason end
    if result.stage ~= nil then group.oddball.stage = result.stage end
    return true
end
