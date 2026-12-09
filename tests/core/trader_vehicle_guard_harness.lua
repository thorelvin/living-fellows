-- SPDX-License-Identifier: MIT
if not TRADER_GUARD_TEST then
    local T = { calls = {}, handlers = {} }
    TRADER_GUARD_TEST = T
    LivingFellows = {}
    T.car, T.neighbor, T.merchant, T.player = {}, {}, {}, {}
    T.privateKey, T.regularKey = {}, {}
    T.merchant.getVehicle = function() return T.car end
    T.player.getVehicle = function() return T.ridden or T.car end
    LivingFellows.TraderVisits = {
        mayDrive = function(actor, vehicle)
            return not T.claimed or vehicle ~= T.car or actor == T.merchant
        end,
        isPrivateKey = function(item) return item == T.privateKey end,
        onActorDeath = function(actor) if actor == T.merchant then T.deaths = (T.deaths or 0) + 1 end end,
    }
    Events = {
        OnGameStart = { Add = function(handler) T.handlers.start = handler end },
        OnCharacterDeath = { Add = function(handler) T.handlers.death = handler end },
    }
    local function class()
        local result = {}
        for _, key in ipairs({ "isValid", "start", "perform", "complete", "attachTrailer" }) do
            result[key] = function()
                T.calls[key] = (T.calls[key] or 0) + 1
                return true
            end
        end
        return result
    end
    ISEnterVehicle, ISSwitchVehicleSeat, ISStartVehicleEngine, ISHotwireVehicle, ISAttachTrailerToVehicle =
        class(), class(), class(), class(), class()
    ISInventoryTransferAction, ISGrabItemAction = class(), class()
    ISInventoryTransferAction.transferItem = function() return true end
    return
end

local T = TRADER_GUARD_TEST
local function action(class, fields)
    fields.forceStop = function(self) self.stops = (self.stops or 0) + 1 end
    return setmetatable(fields, { __index = class })
end

local guard = LivingFellows.TraderVehicleGuard
assert(T.handlers.start == nil and T.handlers.death == nil, "loading the guard must not subscribe to lifecycle events")
guard.install()
guard.install()
assert(T.handlers.start == nil and T.handlers.death == nil, "installing the wrappers must not subscribe to lifecycle events")
local entry = action(ISEnterVehicle, { character = T.player, vehicle = T.car, seat = 0 })
assert(entry:isValid() == true and T.calls.isValid == 1, "vanilla admission while unclaimed")
T.claimed = true
assert(entry:isValid() == false and entry:start() == false and entry.stops == 1 and T.calls.start == nil,
    "current ownership blocks a previously queued start")
local switch = action(ISSwitchVehicleSeat, { character = T.player, seatTo = 0 })
assert(switch:start() == false and switch:perform() == false and switch.stops == 2)
local hotwire = action(ISHotwireVehicle, { character = T.player })
local engine = action(ISStartVehicleEngine, { character = T.player })
assert(hotwire:complete() == false and engine:complete() == false and T.calls.complete == nil)
assert(action(ISAttachTrailerToVehicle, { character = T.player, vehicleA = T.neighbor,
    vehicleB = T.car }):attachTrailer() == false and T.calls.attachTrailer == nil)
entry.character = T.merchant
assert(entry:start() == true and T.calls.start == 1)
assert(action(ISStartVehicleEngine, { character = T.merchant }):complete() == true)
T.ridden = T.neighbor
assert(hotwire:complete() == true, "neighboring stock cars preserve the ordinary action")
local transfer = action(ISInventoryTransferAction, { item = T.regularKey })
assert(transfer:transferItem(T.regularKey) == true and transfer:transferItem(T.privateKey) == false,
    "ordinary keys move and a private key is blocked even in a batched action")
local grab = action(ISGrabItemAction, { item = { getItem = function() return T.privateKey end } })
assert(grab:isValid() == false, "a protected key cannot be picked up from the floor")
guard.onActorDeath(T.player)
guard.onActorDeath(T.merchant)
assert(T.deaths == 1)
