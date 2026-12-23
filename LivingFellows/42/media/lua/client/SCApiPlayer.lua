-- SPDX-License-Identifier: MIT
-- API 1.4 lf.player.think and lf.player.hurt (SCAddonPlayer), for add-on
-- encounters that warn the player first and never kill them.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiPlayer = Api

local function active(record)
    return Host.isPublic14(record) and Host.isActive(record) and not Host.disabledReason(record, "player")
end

local function answer(record, result, reason, path, rule)
    if result then return result end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.think(record, text)
    local player = SC.AddonPlayer
    if not active(record) or not player then return nil, "api_unavailable" end
    return answer(record, player.think(record.id, text))
end

function Api.hurt(record, wounds)
    local player = SC.AddonPlayer
    if not active(record) or not player then return nil, "api_unavailable" end
    return answer(record, player.hurt(record.id, wounds))
end

Host.onDisable("player", function(record)
    if SC.AddonPlayer then SC.AddonPlayer.dropOwner(record.id) end
end)

return Api
