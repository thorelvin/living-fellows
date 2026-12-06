-- SPDX-License-Identifier: MIT
-- The hotwire order must board through the normal driver path, use the
-- game's attempt API, and leave the car without creating a key.
LivingFellows = {}
local SC = LivingFellows
clock, boards, exits, attempts = 0, 0, 0, 0
events, exitBlocked = {}, false
Perks = { Electricity = "electrical", Mechanics = "mechanics" }
CharacterTrait = { BURGLAR = "burglar" }
SC.Call = { method = function(object, name, ...)
    if not object or type(object[name]) ~= "function" then return false end
    local ok, value = pcall(object[name], object, ...)
    return ok, value
end }
SC.GameplayUtil = { nowMs = function() return clock end }
SC.Vehicle = {
    isStationary = function() return true end,
    boardingSquares = function() return { {} } end,
    exit = function(actor, car)
        if exitBlocked then return false, "door_blocked" end
        events[#events + 1] = "exit"
        exits = exits + 1
        actor.car, car.driver = nil, nil
        return true
    end,
    cancelTransaction = function() return true end,
}
SC.ExpeditionPrototype = { isMember = function() return false end }
SC.ExpeditionCar = { boardMember = function(actor, order)
    assert(order.seat == 0 and order.hotwire == true)
    boards = boards + 1
    actor.car, order.car.driver = order.car, actor
    return true
end }
baseCancelCalls, nativeInterruptCalls = {}, {}
campReturns, worldDrops = 0, {}
SC.BaseWork = { cancel = function(actor, reason)
    baseCancelCalls[#baseCancelCalls + 1] = { actor = actor, reason = reason }
    if actor.baseCancelRefusal then return false, actor.baseCancelRefusal end
    local job = actor.campJob
    if not job then return true end
    local loan = job.loan
    if not loan.storage.loaded then return false, "base_storage_unloaded" end
    assert(actor.inventory[1] == loan.item and #actor.inventory == 1
        and #loan.storage.items == 0, "camp return must transfer the original loan once")
    table.remove(actor.inventory, 1)
    loan.storage.items[1] = loan.item
    actor.campJob = nil
    campReturns = campReturns + 1
    return true
end }
SC.NativeActions = { interruptOwnedActivity = function(actor, reason)
    nativeInterruptCalls[#nativeInterruptCalls + 1] = { actor = actor, reason = reason }
    if actor.nativeInterruptRefusal then return false, actor.nativeInterruptRefusal end
    return true
end }
SC.Dialogue = { say = function(actor, topic)
    assert(actor.car == nil, "hotwire result spoken before leaving the car")
    events[#events + 1] = topic
    return true
end }
actor = {
    electrical = 1, mechanics = 2, burglar = false, car = nil,
    getX = function() return 0 end, getY = function() return 0 end,
    getZ = function() return 0 end,
    getVehicle = function(self) return self.car end,
    dropItem = function(self, item)
        worldDrops[#worldDrops + 1] = item
        for i, held in ipairs(self.inventory or {}) do
            if held == item then table.remove(self.inventory, i) return end
        end
    end,
    getPerkLevel = function(self, perk) return self[perk] end,
    hasTrait = function(self, trait) return self[trait] end,
}
player = { getVehicle = function() return nil end,
    getX = function() return 1 end, getY = function() return 0 end,
    getZ = function() return 0 end,
    setHaloNote = function(self, note) self.note = note end }
car = {
    hotwired = false, driver = nil,
    isHotwired = function(self) return self.hotwired end,
    isHotwiredBroken = function() return false end,
    isEngineRunning = function() return false end,
    getDriver = function(self) return self.driver end,
    tryHotwire = function(self, level)
        events[#events + 1] = "attempt"
        attempts = attempts + 1
        assert(level == 1)
        self.hotwired = true
    end,
}
