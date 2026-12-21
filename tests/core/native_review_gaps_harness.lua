-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Actions = SC.NativeActions

local function role(name, owner, implementation)
    SC[owner] = implementation
    assert(SC.provideRole(name, owner))
end

local function newActor()
    local actor = { inventory = {}, characterActions = { add = function() end } }
    function actor:getInventory() return self.inventory end
    function actor:getPrimaryHandItem() return self.primary end
    function actor:setPrimaryHandItem(item) self.primary = item end
    function actor:getSecondaryHandItem() end
    function actor:getVehicle() end
    function actor:isDead() return false end
    function actor:isOnBed() return self.onBed == true end
    function actor:isSittingOnFurniture() return false end
    function actor:isSitOnGround() return false end
    function actor:getCurrentActionContextStateName() return self.onBed and "onbed" or "idle" end
    return actor
end

do
    local actor, order, cancellation = newActor(), { order = "stay", commandSerial = 5 }, nil
    role("orders", "Commands", { peek = function(subject)
        assert(subject == actor)
        return order
    end })
    local options = { minimumMs = 3000, maximumMs = 3000, lookChancePercent = 0 }
    local started, _, record = Actions.beginPacing(actor, "finished_work", options)
    assert(started == true and record.commandSerial == 5, "a7: pacing must capture the current orders serial")
    local function cancel(subject, reason)
        assert(subject == actor)
        cancellation = reason
        return Actions.cancelPacing(subject, reason)
    end
    local native = { pacingStatus = Actions.pacingStatus, cancelPacing = cancel, stopDirect = function() return true end }
    local ctx = { native = native, actor = actor, commands = order, current = SC_TEST_CLOCK, state = {} }
    local pacing = SC_TEST_CAPTURED_LOCALS.SCDecision.OwnedActivity.pacing
    pacing(ctx)
    assert(ctx.state.currentKey == "pacing_hold" and cancellation == nil and Actions.peekPacing(actor) == record,
        "a7: pacing must continue while the order serial is unchanged")
    order.commandSerial = 6
    pacing(ctx)
    assert(cancellation == "new_order" and Actions.peekPacing(actor) == nil,
        "a7: a new order must cancel the pacing hold")
end

local function currentAction(actor)
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    assert(queue.current and queue.current == queue.queue[1], "test needs a retained native action")
    return queue.current
end

do
    local actor, generator, permitted, completed = newActor(), {}, true, 0
    local owner = SC.GeneratorServices
    local originalGuard = owner.canContinue
    owner.canContinue = function(subject, target, id)
        assert(subject == actor and target == generator and id == "generator-job")
        return permitted
    end
    ISActivateGenerator = ISBaseTimedAction:derive("ISActivateGenerator")
    function ISActivateGenerator:isValid() return true end
    function ISActivateGenerator:start() end
    function ISActivateGenerator:complete() completed = completed + 1 return true end
    assert(SC_TEST_NATIVE_STARTERS.startGeneratorService(actor, generator, "start", "generator-job"))
    local action = currentAction(actor)
    assert(action:isValid() == true)
    permitted = false
    assert(action:isValid() == false and action:complete() == false and completed == 0,
        "r3: invalid generator service must not complete")
    owner.canContinue = originalGuard
end

do
    local actor, vehicle, permitted = newActor(), {}, true
    local owner = SC.VehicleUpkeep
    local originalGuard = owner.canApproach
    owner.canApproach = function(subject, target, id)
        assert(subject == actor and target == vehicle and id == "vehicle-job")
        return permitted
    end
    ISPathFindAction = ISBaseTimedAction:derive("ISPathFindAction")
    function ISPathFindAction:pathToVehicleArea(subject, target, area)
        assert(subject == actor and target == vehicle and area == "Engine")
        return ISBaseTimedAction.new(self, subject)
    end
    function ISPathFindAction:isValid() return true end
    function ISPathFindAction:start() end
    assert(SC_TEST_NATIVE_STARTERS.startVehicleAreaApproach(actor, vehicle, "Engine", "vehicle-job"))
    local action = currentAction(actor)
    assert(action:isValid() == true)
    permitted = false
    assert(action:isValid() == false, "r4: cancelled vehicle work must invalidate its approach")
    owner.canApproach = originalGuard
end

do
    local actor, permitted, transferred = newActor(), true, 0
    local source = { hasFluid = function() return true end, isTaintedWater = function() return false end }
    local fluid = { getAmount = function() return transferred end }
    local bucket = {
        getContainer = function() return actor.inventory end,
        getFluidContainer = function() return fluid end,
    }
    function actor.inventory:contains(item) return item == bucket end
    SC.GameplayUtil.projectedCarryLoad = function() return 1, 20 end
    role("cleaningWork", "BaseWork", { canMixCleaning = function(subject, id, water, item, fromWorld)
        assert(subject == actor and id == "cleaning-job" and water == source and item == bucket and fromWorld == true)
        return permitted
    end })
    ISTakeWaterAction = ISBaseTimedAction:derive("ISTakeWaterAction")
    function ISTakeWaterAction:new(subject, item, water)
        local action = ISBaseTimedAction.new(self, subject)
        action.item, action.waterObject, action.waterUnit = item, water, 2
        return action
    end
    function ISTakeWaterAction:getDuration() return 100 end
    function ISTakeWaterAction:isValid() return true end
    function ISTakeWaterAction:start() end
    function ISTakeWaterAction:transferFluid(amount) transferred = transferred + amount end
    assert(SC_TEST_NATIVE_STARTERS.startCleaningFluidTransfer(actor, source, bucket, 1, "cleaning-job", true))
    local action = currentAction(actor)
    action:transferFluid(0.25)
    assert(transferred == 0.25, "test needs a live world-water transfer")
    permitted = false
    -- Call the transfer boundary directly. isValid separately rejects the
    -- action, so testing it alone could miss a stale transfer callback.
    action:transferFluid(0.25)
    assert(transferred == 0.25, "r5: the native transfer callback must recheck cleaning permission")
end

do
    local actor, notices = newActor(), {}
    role("bedExitNotice", "Downtime", { noteNativeBedExit = function(subject, reason)
        notices[#notices + 1] = { subject, reason }
    end })
    local beds = SC_TEST_CAPTURED_LOCALS.SCNativeActions.activeBedActions
    beds[actor] = { failed = true, failure = "interrupted_bed_entry", pose = "bed" }
    Actions.activityStatus(actor)
    Actions.activityStatus(actor)
    assert(#notices == 1 and notices[1][1] == actor and notices[1][2] == "interrupted_bed_entry",
        "r9: bed exit must report the original actor and reason exactly once")
end

do
    local actor, surface, checked = newActor(), {}, false
    role("campRecipes", "CampCraft", {
        recipe = function(key)
            assert(key == "needs_surface")
            return { surface = true }
        end,
        validSurface = function(subject, candidate)
            assert(subject == actor and candidate == surface)
            checked = true
            return false
        end,
    })
    local accepted, reason = SC_TEST_NATIVE_STARTERS.startCampCraft(actor, { recipe = "needs_surface", surface = surface })
    assert(checked and not accepted and reason == "camp_craft_surface_unavailable"
        and ISTimedActionQueue.getTimedActionQueue(actor).current == nil,
        "r10: a surface recipe must refuse an invalid work surface")
end

print("NATIVE_REVIEW_GAPS_PASS checks=6")
