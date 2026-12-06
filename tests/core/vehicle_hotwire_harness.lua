-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Hotwire = SC.VehicleHotwire
local function check(value, label) assert(value, label) end
local function defersCampWork()
    return type(Hotwire.defersCampWork) == "function" and Hotwire.defersCampWork(actor)
end
check(Hotwire.canHotwire(actor), "electrical 1 and mechanics 2 qualifies")
actor.mechanics = 1
check(not Hotwire.canHotwire(actor), "lower mechanics does not qualify")
actor.burglar = true
check(Hotwire.canHotwire(actor), "burglar qualifies without the skills")
actor.mechanics, actor.burglar = 2, false
check(Hotwire.request(actor, car, player), "qualified squad member accepts order")
check(not defersCampWork(), "an ordinary hotwire order does not defer camp cleanup")
check(Hotwire.step(actor, {}) and boards == 1 and actor.car == car,
    "driver boards through verified expedition car path")
check(Hotwire.step(actor, {}) and attempts == 0,
    "native hotwire waits for the timed action")
clock = clock + 4001
check(Hotwire.step(actor, {}) and attempts == 1,
    "native game hotwire attempted with companion electrical skill")
clock = clock + 1501
check(Hotwire.step(actor, {}) and car.hotwired and exits == 1
    and actor.car == nil and not Hotwire.active(actor),
    "success is read back and driver exits without any key")
check(events[#events - 2] == "attempt" and events[#events - 1] == "exit"
    and events[#events] == "vehicle.hotwire.success",
    "success line is spoken only after the verified vehicle exit")
check(not Hotwire.request(actor, car, player),
    "already hotwired car has no hotwire order")
car.hotwired = false
car.tryHotwire = function()
    events[#events + 1] = "attempt"
    attempts = attempts + 1
end
check(Hotwire.request(actor, car, player), "second attempt can be ordered")
Hotwire.step(actor, {})
Hotwire.step(actor, {})
clock = clock + 4001
Hotwire.step(actor, {})
clock = clock + 1501
exitBlocked = true
check(Hotwire.step(actor, {}) and attempts == 2 and exits == 1
    and Hotwire.active(actor) and events[#events] == "attempt",
    "blocked door holds the result without speaking")
exitBlocked = false
check(not Hotwire.step(actor, {}) and exits == 2
    and events[#events - 1] == "exit"
    and events[#events] == "vehicle.hotwire.failure",
    "failed native roll is spoken after companion exits")

car.tryHotwire = function(self)
    attempts = attempts + 1
    self.hotwired = true
end
check(Hotwire.request(actor, car, player), "third attempt starts")
Hotwire.step(actor, {})
Hotwire.step(actor, {})
clock = clock + 4001
Hotwire.step(actor, {})
clock = clock + 1501
exitBlocked = true
local saidBefore = #events
check(Hotwire.step(actor, {}) and Hotwire.active(actor),
    "successful attempt waits for a blocked exit")
clock = clock + 15001
check(Hotwire.step(actor, {}) and Hotwire.active(actor)
    and player.note:find("Car hotwired", 1, true)
    and #events == saidBefore,
    "exit timeout reports the verified result without speaking from the car")
exitBlocked = false
check(Hotwire.step(actor, {}) and actor.car == nil
    and events[#events] == "vehicle.hotwire.success"
    and not Hotwire.active(actor),
    "the later exit delivers the result line exactly once")
-- An incomplete camp return may delay BaseWork cleanup without vetoing the
-- player-owned car order. Neither that order nor a retry owns the loan.
car.hotwired = false
car.tryHotwire = function(self, level)
    assert(level == 1)
    attempts = attempts + 1
    self.hotwired = true
end
local storage = { loaded = false, items = {} }
local tool = { id = 42, type = "Base.Mop" }
local job = { id = "clean-1", lease = "fixture-cleaner",
    loan = { item = tool, storage = storage } }
local receipt = job.loan
actor.inventory, actor.campJob = { tool }, job
local function heldCampLoan(label)
    check(actor.campJob == job and job.id == "clean-1" and job.lease == "fixture-cleaner"
        and job.loan == receipt and receipt.storage == storage and receipt.item == tool
        and #actor.inventory == 1 and actor.inventory[1] == tool and #storage.items == 0
        and #worldDrops == 0 and campReturns == 0, label)
end

local originalBoards, originalAttempts, originalExits = boards, attempts, exits
local baseCalls, nativeCalls = #baseCancelCalls, #nativeInterruptCalls
actor.baseCancelRefusal = "base_storage_changed"
local accepted, reason = Hotwire.request(actor, car, player)
check(not accepted and reason == "base_storage_changed" and not Hotwire.active(actor)
    and not defersCampWork() and #baseCancelCalls == baseCalls + 1 and #nativeInterruptCalls == nativeCalls
    and actor.car == nil and boards == originalBoards,
    "a different camp cancellation failure still refuses the hotwire order")
heldCampLoan("camp refusal leaves the job, loan and exact inventory intact")

actor.baseCancelRefusal = nil
actor.nativeInterruptRefusal = "unowned_native_action_active"
accepted, reason = Hotwire.request(actor, car, player)
check(not accepted and reason == "unowned_native_action_active" and not Hotwire.active(actor)
    and not defersCampWork() and #baseCancelCalls == baseCalls + 2 and #nativeInterruptCalls == nativeCalls + 1
    and actor.car == nil and boards == originalBoards,
    "unloaded camp storage does not bypass a separate native activity refusal")
heldCampLoan("native refusal leaves the job, loan and exact inventory intact")

actor.nativeInterruptRefusal = nil
check(Hotwire.request(actor, car, player) and defersCampWork(),
    "only an accepted storage-blocked order defers camp cleanup")
clock = clock + 60001
check(not defersCampWork() and Hotwire.active(actor),
    "camp cleanup is released when the hotwire deadline expires")
local continued, afterDeadline = Hotwire.step(actor, {})
check(not continued and afterDeadline == "hotwire_timeout" and not Hotwire.active(actor)
    and not defersCampWork() and boards == originalBoards
    and attempts == originalAttempts and exits == originalExits,
    "an expired order aborts without attempting or retaining camp deferral")
heldCampLoan("the timed-out order leaves the exact loan available for a later retry")

accepted, reason = Hotwire.request(actor, car, player)
check(accepted and reason == "hotwire_ordered" and Hotwire.active(actor) and defersCampWork()
    and #baseCancelCalls == baseCalls + 4 and #nativeInterruptCalls == nativeCalls + 3
    and baseCancelCalls[#baseCancelCalls].actor == actor
    and baseCancelCalls[#baseCancelCalls].reason == "player_hotwire_order"
    and nativeInterruptCalls[#nativeInterruptCalls].actor == actor
    and nativeInterruptCalls[#nativeInterruptCalls].reason == "player_hotwire_order",
    "the hotwire order first asks both normal owners to yield")
heldCampLoan("the accepted order does not reset or transfer the pending camp loan")

local function refuseSecondOrder()
    local acceptedAgain, why = Hotwire.request(actor, car, player)
    check(not acceptedAgain and why == "hotwire_already_ordered"
        and #baseCancelCalls == baseCalls + 4 and #nativeInterruptCalls == nativeCalls + 3,
        "a second order cannot restart the work or repeat interruption while hotwire is active")
end
refuseSecondOrder()
check(Hotwire.step(actor, {}) and boards == originalBoards + 1 and actor.car == car
    and defersCampWork(), "hotwire defers camp cleanup while boarding")
check(Hotwire.step(actor, {}) and attempts == originalAttempts, "hotwire waits for native timing")
clock = clock + 4001
check(Hotwire.step(actor, {}) and attempts == originalAttempts + 1 and defersCampWork(),
    "hotwire makes one native attempt while camp storage remains unavailable")
refuseSecondOrder()
heldCampLoan("boarding and native attempt keep the exact original camp loan")
clock = clock + 1501
exitBlocked = true
local waiting, atExit = Hotwire.step(actor, {})
check(waiting and atExit == "hotwire_waiting_for_exit" and defersCampWork()
    and exits == originalExits and actor.car == car,
    "camp cleanup stays deferred while the hotwire job waits for its bounded exit")
refuseSecondOrder()
exitBlocked = false
check(Hotwire.step(actor, {}) and car.hotwired and actor.car == nil and car.driver == nil
    and exits == originalExits + 1 and not Hotwire.active(actor) and not defersCampWork()
    and events[#events] == "vehicle.hotwire.success"
    and #baseCancelCalls == baseCalls + 4,
    "hotwire exits and reports success before camp cleanup can run")
heldCampLoan("finishing the hotwire order leaves the exact camp loan entirely intact")

-- A blocked exit outlasts the job's 15 s exit window. The receipt keeps
-- trying to leave the car until a minute after the attempt; the camp return
-- stays deferred for exactly that window and no longer.
car.hotwired = false
check(Hotwire.request(actor, car, player) and defersCampWork(),
    "a fresh storage-blocked order defers camp cleanup")
Hotwire.step(actor, {})
Hotwire.step(actor, {})
clock = clock + 4001
Hotwire.step(actor, {})
clock = clock + 1501
exitBlocked = true
local attemptAt = clock
check(Hotwire.step(actor, {}) and car.hotwired and actor.car == car and defersCampWork(),
    "the verified attempt waits at a blocked door with camp cleanup deferred")
clock = clock + 15001
local held, heldReason = Hotwire.step(actor, {})
check(held and heldReason == "hotwire_exit_blocked" and Hotwire.active(actor) and actor.car == car
    and defersCampWork(), "after the job's exit timeout the seated companion still defers camp cleanup")
heldCampLoan("the exit timeout keeps the exact camp loan")
clock = attemptAt + 59999
check(Hotwire.active(actor) and defersCampWork(), "the deferral lasts until the receipt's exit window closes")
clock = attemptAt + 60000
check(not Hotwire.active(actor) and not defersCampWork(),
    "the deferral ends with the receipt's exit window even while the door stays blocked")
exitBlocked = false
check(Hotwire.step(actor, {}) and actor.car == nil and events[#events] == "vehicle.hotwire.success"
    and not Hotwire.active(actor) and not defersCampWork(),
    "the later exit delivers the result and clears the receipt")
heldCampLoan("the late exit leaves the exact camp loan for normal cleanup")

local returned, returnReason = SC.BaseWork.cancel(actor, "base_work_cancelled")
check(not returned and returnReason == "base_storage_unloaded",
    "camp cleanup can retry normally while storage is still unavailable")
heldCampLoan("the unavailable retry keeps the original job and owned item")
storage.loaded = true
check(SC.BaseWork.cancel(actor, "base_work_cancelled") and actor.campJob == nil
    and #actor.inventory == 0 and #storage.items == 1 and storage.items[1] == tool
    and #worldDrops == 0 and campReturns == 1,
    "normal camp cleanup returns the exact loan after storage comes back")
check(SC.BaseWork.cancel(actor, "base_work_cancelled") and #storage.items == 1
    and storage.items[1] == tool and campReturns == 1,
    "repeated cleanup cannot return or recreate the item a second time")

print("vehicle hotwire checks passed")
