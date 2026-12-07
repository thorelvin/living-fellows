-- SPDX-License-Identifier: MIT

local SC, f = LivingFellows, LivingFellows.TestFixture
local response = SC.CampFireResponse
local check = f.check
local camp = {id = "fire-test", zones = {{kind = "area", x1 = 22, y1 = 27, x2 = 40, y2 = 33, z = 0}}}
SC.BaseLife.active = function() return camp end
SC.BaseLife.storageRows = function() return {} end
SC.Dialogue.say = function() end
SC.Senses.cached = function() return nil end
local live, started, cancelled = {}, 0, 0
SC.NativeActions = {
    startCampFireAction = function(actor, spec)
        local valid, why = spec.valid()
        assert(valid, tostring(why))
        local handle = {spec = spec, status = "active"}
        live[actor] = handle
        started = started + 1
        return true, "fire_started", handle
    end,
    campFireActionStatus = function(actor, handle)
        return handle.status, handle.reason, handle.receipt
    end,
    cancelCampFireAction = function(actor, handle)
        assert(handle == live[actor])
        cancelled = cancelled + 1
        handle.status, handle.reason = "failed", "cancelled"
        return true
    end,
}
local orders = {}
SC.Commands.peek = function(actor) return orders[actor] end
SC.Commands.effective = SC.Commands.peek
local snapshot = { immediateCount = 0 }
local assessment = { critical = false, downed = false, bleedingCount = 0 }
local function pulse(actor, input)
    return response.update(actor, orders[actor], input or snapshot, assessment)
end
local function tile(x, y)
    return f.cell:getGridSquare(x, y, 0)
end
local function ignite(square, protected, event)
    local fire = { __class = "IsoFire", data = protected and {LF_IntentionalPyreOrder = "production-order:89"} or nil }
    function fire:getSquare() return square end
    function fire:isPermanent() return false end
    function fire:isCampfire() return false end
    function fire:hasModData() return self.data ~= nil end
    function fire:getModData() return self.data end
    if event ~= false then response.observeFire(fire) end
    square.fire, square.flags = fire, { burning = true }
    return fire
end
local function clear(square)
    square.fire, square.flags = nil, {}
end
local function worker(index, x, y, equip)
    local actor = f.actor("fire-worker-" .. tostring(index), x, y)
    f.registry[actor.id] = actor
    orders[actor] = { recruited = true, order = "base_duty", commandSerial = 1 }
    local stock = equip ~= false and f.item("Base.Extinguisher", "Item", { currentUses = 3 })
    if stock then actor.inventory:AddItem(stock) end
    return actor, stock
end
local function finish(actor, stock)
    local handle = live[actor]
    local verified = handle.spec.commit(function()
        clear(handle.spec.square)
        stock.currentUses = stock.currentUses - 1
        return true, "effect", {amountUsed = 1}
    end)
    check(verified, "the native singleton effect runs under its exact supervisor")
    handle.status, handle.receipt = "completed", {achieved = true, amountUsed = 1}
    local handled, why = pulse(actor)
    check(handled and why == "fire_extinguished", "the proved singleton effect settles")
end

LosUtil.openGround(30, 30, 19)
local w1, s1 = worker(1, 23, 30)
local w2, s2 = worker(2, 29, 30)
local w3, s3 = worker(3, 35, 30)
local w4, s4 = worker(4, 41, 30)
local p = tile(24, 29)
ignite(p, true)
check(SC.Production.isIntentionalPyre(p), "the exact native pyre tag protects the intended fire")
local target1, target2, target3, target4 = tile(24, 30), tile(30, 30), tile(36, 30), tile(42, 30)
ignite(target1)
ignite(target2)
ignite(target3)
ignite(target4)
check(not SC.Navigation.campFireEdge(w1, w1.square, target1), "a responder cannot walk into the live fire")
local coldBBQ = { __class = "IsoBarbecue" }
function coldBBQ:isLit() return false end
target1.objects[#target1.objects + 1] = coldBBQ
local handled, why = pulse(w1)
check(handled and live[w1] and live[w1].spec.square == target1,
    "an adjacent accidental fire on a cold BBQ tile is eligible beside the deliberate pyre: " .. tostring(why))
check(pulse(w2) and live[w2].spec.square == target2, "another responder claims its own fire")
check(pulse(w3) and live[w3].spec.square == target3, "the third responder may join")
check(not pulse(w4) and not live[w4] and started == 3, "the fourth responder waits for a slot")
check(SC.ActionSupervisor.isReserved(s1), "the responder's supply is reserved exactly")
finish(w1, s1)
check(s1.currentUses == 2 and p.fire ~= nil, "one dose suppressed only the accidental tile")
check(pulse(w4) and live[w4].spec.square == target4, "a released slot admits the fourth worker")
orders[w4].commandSerial = 2
check(not pulse(w4) and cancelled == 1 and s4.currentUses == 3 and target4.fire,
    "an explicit command cancels the owned suppression without consumption or effect")
clear(target2)
check(not live[w2].spec.valid(), "a player or rain removing the fire invalidates stock complete")
check(not pulse(w2) and s2.currentUses == 3, "vanished fire does not use a second dose")
local danger = { immediateCount = 1 }
check(not pulse(w3, danger) and target3.fire and s3.currentUses == 3,
    "new contact preempts a live suppression")
check(not SC.ActionSupervisor.current(w1) and not SC.ActionSupervisor.current(w2)
    and not SC.ActionSupervisor.current(w3) and not SC.ActionSupervisor.current(w4),
    "every responder token is fully released")
clear(target3)
clear(target4)
clear(p)
response.reset()
ignite(p)
check(not SC.Production.isIntentionalPyre(p), "an accidental reignition on the same tile has no pyre protection")
clear(p)
response.reset()

local retreater, retreatSupply = worker(5, 39, 36)
local outdoorFire, dangerousRear = tile(40, 36), tile(39, 37)
ignite(outdoorFire)
check(pulse(retreater) and live[retreater], "the exposed stand initially has a verified retreat")
ignite(dangerousRear)
local backingOff, withdrawReason = pulse(retreater)
check(backingOff and withdrawReason == "fire_withdrawing" and retreatSupply.currentUses == 3
    and not SC.ActionSupervisor.current(retreater) and outdoorFire.fire ~= nil,
    "a spreading fire ends the action and chooses safe retreat before paying for suppression")
local nextPosition = retreater.lastIntent and retreater.lastIntent.targetPosition
check(nextPosition and not SC.Topology.squareHazards(
    f.cell:getGridSquare(nextPosition.x, nextPosition.y, nextPosition.z)).fire,
    "the actual withdrawal step cannot walk into fire")
clear(dangerousRear)
clear(outdoorFire)
response.reset()

local waiting, waitingSupply = worker(6, 30, 35)
local stubborn = tile(31, 35)
ignite(stubborn)
check(pulse(waiting) and live[waiting], "a stalled native action holds an exact owned tile")
f.clock = f.clock + 120500
check(not pulse(waiting) and not SC.ActionSupervisor.current(waiting) and waitingSupply.currentUses == 3,
    "the response expires after two minutes with its item and ownership settled")
f.clock = f.clock + 11000
check(not pulse(waiting) and not SC.ActionSupervisor.current(waiting), "an unchanged timeout cannot spin another response")
clear(stubborn)
response.reset()

local leader, leaderSupply = worker(7, 33, 35)
local quarantined, restrictedSupply = worker(8, 35, 35)
local scene = tile(34, 35)
ignite(scene)
local leaderActor = leader
local restrictedId = quarantined.id
SC.BaseWatch = { isLeader = function(actor) return actor == leaderActor end }
SC.BaseLife.restriction = function(id) return id == restrictedId and "quarantine" or nil end
check(not pulse(leader) and not SC.ActionSupervisor.current(leader),
    "the dedicated Base Watch leader never takes a fire assignment")
check(not pulse(quarantined) and not SC.ActionSupervisor.current(quarantined),
    "an active infection restriction prevents dispatch")
restrictedId = nil
check(pulse(quarantined) and live[quarantined], "lifting the restriction allows ordinary response")
restrictedId = quarantined.id
check(not live[quarantined].spec.valid() and not pulse(quarantined)
    and not SC.ActionSupervisor.current(quarantined) and restrictedSupply.currentUses == 3,
    "a newly applied restriction also cancels the already queued action without spending a dose")
restrictedId, leaderActor = nil, nil
check(pulse(leader) and live[leader], "the worker can respond once another person takes the watch")
leaderActor = leader
check(not live[leader].spec.valid() and not pulse(leader)
    and not SC.ActionSupervisor.current(leader) and leaderSupply.currentUses == 3,
    "taking responsibility for Base Watch cancels active suppression without spending a dose")
response.reset()

-- A burning pyre is meant to burn. A resident standing right beside it, with
-- an extinguisher in hand, leaves it alone.
local keeper, keeperSupply = worker(9, 26, 32)
local pyre = tile(27, 32)
ignite(pyre, true)
check(not pulse(keeper) and not live[keeper] and not SC.ActionSupervisor.current(keeper)
        and keeperSupply.currentUses == 3 and pyre.fire ~= nil,
    "a lone intentional pyre beside a resident draws no response")
clear(pyre)
response.reset()

-- Only the residents below are on base duty from here on.
for actor in pairs(orders) do orders[actor] = nil end
SC.Medical = SC.Medical or {}
local assessCached = SC.Medical.assessCached
local assessments = {}
SC.Medical.assessCached = function(actor) return assessments[actor] or assessment end

-- A downed resident beside a fire cannot respond, so it must not hold back a
-- healthy resident 7 meters away.
local helper = worker(10, 23, 28)
local fallen = worker(11, 31, 28)
assessments[fallen] = { critical = true, downed = true, bleedingCount = 1 }
local beside = tile(30, 28)
ignite(beside)
check(not response.update(fallen, orders[fallen], snapshot, assessments[fallen])
        and not SC.ActionSupervisor.current(fallen),
    "a downed resident beside the fire does not respond")
local helping, helpWhy = pulse(helper)
check(helping == true and SC.ActionSupervisor.current(helper) ~= nil,
    "a healthy resident responds at once instead of waiting for a downed neighbour: " .. tostring(helpWhy))
clear(beside)
response.reset()

-- A healthy resident nearer the fire gets the first chance, but only briefly.
local second = worker(12, 23, 32)
local nearer = worker(13, 31, 32)
local ahead = tile(30, 32)
ignite(ahead)
check(not pulse(second) and not SC.ActionSupervisor.current(second),
    "a farther resident first leaves the fire to a capable nearer one")
f.clock = f.clock + 1000
check(not pulse(second), "the nearer resident keeps its first chance within the grace period")
f.clock = f.clock + 2100
local stepping, stepWhy = pulse(second)
check(stepping == true and SC.ActionSupervisor.current(second) ~= nil,
    "the farther resident responds once the nearer one has let the grace period pass: " .. tostring(stepWhy))
clear(ahead)
response.reset()
SC.Medical.assessCached = assessCached
print("CAMP_FIRE_RESPONSE_PASS checks=" .. tostring(f.checks()))
