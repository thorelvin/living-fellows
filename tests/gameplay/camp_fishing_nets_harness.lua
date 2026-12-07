-- SPDX-License-Identifier: MIT

local SC, f = LivingFellows, LivingFellows.TestFixture
local nets = SC.FishingNets
local checks, wallClock, hourOfDay = 0, 1000, 8
local function check(ok, why)
    checks = checks + 1
    assert(ok, "camp fishing nets " .. checks .. ": " .. why)
end
local function tile(x, y) return f.cell:getGridSquare(x, y, 0) end
local bank, water = tile(35,35), tile(35,34)
local fishZone = {id="zone:fish", kind="fishing", x1=35, x2=36, y1=35, y2=36, z=0}
local base = {id="base:fish", zones={fishZone}, settings={}, fishingNets={}}
local workBoat, clockStopped, dutyAngler = false, false, true
local residents, orders, supplies, state = {}, {}, {}, {}
local tools = f.inventory({})
local toolStorage = {id="tools:1", category="tools"}
local catchItems, stockStarts = {}, 0

getGameTime = function() return {getTimeOfDay=function() return hourOfDay end} end
SC.GameplayUtil.nowMs = function() return wallClock end
SC.GameplayUtil.canSee = function() return true end
SC.GameplayUtil.movingBlocker = function() return nil end
SC.GameplayUtil.inventoryLoad = function() return 1, 10, 0.1 end
SC.GameplayUtil.containerHasRoom = function() return true end
SC.Topology.squareIsWater = function(square) return square == water end
SC.Topology.squareHazards = function(square) return square.hazard or {} end
SC.BaseLife.active = function() return base end
SC.BaseLife.resident = function(id) return residents[id] end
SC.BaseLife.restriction = function() return nil end
SC.BaseLife.outdoorNightRestricted = function() return clockStopped end
SC.BaseLife.withinWorkReach = function() return true end
SC.BaseLife.hasDutyAngler = function() return dutyAngler end
SC.BaseLife.storageRows = function(category) return category=="tools" and {toolStorage} or {} end
SC.BaseLife.resolveContainer = function(row) if row == toolStorage then return tools end end
SC.BaseLife.storageAcceptsDeposit = function() return true end
SC.BaseWatch = {isLeader=function() return workBoat end}
SC.BaseAlert = {preempts=function() return false end}
SC.Commands.effective = function(actor) return orders[actor] end
SC.Senses.cached = function() return nil end
SC.Navigation.cancel = function() return true end
SC.Fishing.surveyNetBank = function(_, _, accepts)
    local site = {bank={x=35,y=35,z=0}, water={x=35,y=34,z=0}, zoneId="zone:fish"}
    if accepts(site, fishZone) then return site end
    return nil, "no_fishing_water"
end
SC.Fishing.netSupply = function(actor, _, kind) return supplies[actor] and supplies[actor][kind], true end
SC.Fishing.acceptNetCatch = function(actor, item) catchItems[#catchItems+1] = {actor=actor,item=item} end
SC.BaseWork.depositToStorage = function(actor, _, _, container, item)
    actor:getInventory():Remove(item)
    container:AddItem(item)
    return true, "base_supply_returned"
end
SC.BaseWork.cancelHabitWithdrawal = function() return true end
SC.NativeFishingNets.find = function(square)
    if not square then return nil, "fishing_net_water_unloaded" end
    return square.net
end
SC.NativeFishingNets.age = function(square) return square.age end
SC.NativeFishingNets.baitStrength = function(square) return square.bait end
SC.NativeActions = {}
SC.NativeActions.startFishingNetAction = function(actor, spec)
    check(spec.valid(), "controller queues only an eligible exact context")
    stockStarts = stockStarts + 1
    local handle = {spec=spec, phase="active"}
    state[actor] = handle
    return true, "native_"..spec.operation, handle
end
SC.NativeActions.fishingNetActionStatus = function(_, handle)
    return handle.phase, handle.reason, handle.effect
end
SC.NativeActions.cancelFishingNetAction = function(actor, handle)
    assert(handle == state[actor])
    handle.phase = "failed"
    return true
end

local function resident(name, role)
    local actor = f.actor(name, 35, 35)
    f.registry[name] = actor
    residents[name] = {baseId=base.id,role=role,duty=true}
    orders[actor] = {order="base_duty",commandSerial=1}
    return actor
end
local function item(actor, kind)
    local object = f.item(kind, "Item", {})
    actor:getInventory():AddItem(object)
    return object
end
local function complete(actor, effect)
    local handle = state[actor]
    check(handle.spec.commit(function()
        assert(handle.spec.valid(), "live commit context was lost")
        assert(handle.spec.settle(effect), "controller did not account for native effect")
        return true, "fixture_native_effect"
    end), "stock effect committed under the current exclusive supervisor token")
    handle.phase, handle.effect = "completed", effect
    check(nets.update(actor, {}, residents[actor.id].role == "angler"), "completed native action was acknowledged")
end
local function object()
    local data = {}
    return {getModData=function() return data end}
end

local first, second = resident("angler-1", "angler"), resident("angler-2", "angler")
local spare = resident("warehouse-worker", "generalist")
local explicitItem = item(first, "Base.FishingNet")
supplies[first] = {net_item={item=explicitItem}}
supplies[second] = {net_item={item=item(second, "Base.FishingNet")}}

check(nets.update(first, {}, true) and state[first].spec.operation == "place", "Angler queues a net")
check(not nets.update(second, {}, true) and stockStarts == 1, "two anglers do not place on the same tile")
local firstHandle = state[first]
orders[first].order = "follow"
check(not firstHandle.spec.valid(), "an explicit order invalidates the in-flight physical receipt")
check(nets.cancel(first, "command_changed") and first:getInventory():contains(explicitItem),
    "the preempted plan releases its exact supply")
orders[first].order = "base_duty"
check(nets.update(second, {}, true) and stockStarts == 2, "another Angler acquires the released claim")
local physical = object()
-- A native placement proves the empty tile before adding the world object.
local placement = state[second]
check(placement.spec.commit(function()
    assert(placement.spec.valid())
    water.net, water.age = physical, 0
    second:getInventory():Remove(supplies[second].net_item.item)
    return placement.spec.settle({object=physical})
end), "exact place settled")
placement.phase, placement.effect = "completed", {object=physical}
check(nets.update(second, {}, true), "registered placement acknowledged")
local row = base.fishingNets[1]
check(row and row.id == physical:getModData().LF_FishingNetId, "world identity and camp row agree")

water.age, hourOfDay = 10, 8
clockStopped = true
check(not nets.update(second, {}, true) and stockStarts == 2, "curfew tolerates overdue nets without spending")
clockStopped, water.age = false, 16
check(not nets.update(second, {}, true, true) and stockStarts == 2, "existing catch gets delivery before net work")
check(nets.update(second, {}, true) and state[second].spec.operation=="check", "overdue check reaches stock command")
local caught = item(second, "Base.Crayfish")
complete(second, {object=physical,catches={caught},hours=16})
check(#catchItems == 1 and catchItems[1].item == caught and catchItems[1].actor == second,
    "verified exact stock catch enters shared delivery")
check(nets.abandon(base) and base.fishingNetsLeftBehind == 1 and water.net == physical,
    "abandon leaves the precise deployed world item")

dutyAngler, base.zones = false, {}
check(nets.needsRecovery(spare) and nets.update(spare, {}, false)
    and state[spare].spec.operation == "remove", "non-Angler safely retrieves a retired net")
local recovered = item(spare, "Base.FishingNet")
local recovery = state[spare]
check(recovery.spec.commit(function()
    assert(recovery.spec.valid())
    water.net = nil
    return recovery.spec.settle({recovered=recovered})
end), "stock removal transfers exact recovery custody")
recovery.phase, recovery.effect = "completed", {recovered=recovered}
check(nets.update(spare, {}, false) and row.returner == spare.id,
    "verified removal keeps the carrier until actual return")
check(nets.update(spare, {}, false) and #base.fishingNets == 0 and tools:contains(recovered),
    "ready Tools shelf receives the exact returned net")

-- A world object at the same coordinates with a different identity is the
-- player's, even if its stock timestamp is positive.
base.fishingNets[1] = row
row.returner, water.net = nil, object()
check(not nets.update(spare, {}, false) and #base.fishingNets == 0 and water.net ~= nil,
    "lost managed identity never adopts the replacement")

-- With no Tools or General shelf to take a pulled net, the carrier gives up
-- custody after 30 s and keeps the net instead of waiting for good.
do
    local kept = {id="base:fish:net:35:34:kept", zoneId="zone:fish", x=35, y=34, z=0, bx=35, by=35,
        returner=spare.id}
    base.fishingNets, water.net = {kept}, nil
    local broken = item(spare, "Base.BrokenFishingNet")
    broken:getModData().LF_FishingNetReturn = kept.id
    local priorRows = SC.BaseLife.storageRows
    SC.BaseLife.storageRows = function() return {} end
    local handled, why = nets.update(spare, {}, false)
    check(handled and why == "fishing_net_storage_wait", "a carrier first waits for a shelf")
    wallClock = wallClock + 29000
    handled, why = nets.update(spare, {}, false)
    check(handled and why == "fishing_net_storage_wait" and #base.fishingNets == 1, "the wait lasts 30 s")
    wallClock = wallClock + 1000
    handled, why = nets.update(spare, {}, false)
    check(handled and why == "fishing_net_kept" and #base.fishingNets == 0
        and spare:getInventory():contains(broken) and broken:getModData().LF_FishingNetReturn == nil,
        "after 30 s the carrier keeps the net and the camp stops counting it")
    check(not nets.update(spare, {}, false) and not nets.needsRecovery(spare),
        "the carrier is free for other work")
    SC.BaseLife.storageRows = priorRows

    -- A deposit walk that never finishes is also bounded, at 3 minutes.
    local walking = {id="base:fish:net:35:34:walk", zoneId="zone:fish", x=35, y=34, z=0, bx=35, by=35,
        returner=spare.id}
    base.fishingNets = {walking}
    local slow = item(spare, "Base.FishingNet")
    slow:getModData().LF_FishingNetReturn = walking.id
    local priorDeposit, priorCancel = SC.BaseWork.depositToStorage, SC.BaseWork.cancelHabitWithdrawal
    local cancels = 0
    SC.BaseWork.depositToStorage = function() return true, "move_to_base_storage" end
    SC.BaseWork.cancelHabitWithdrawal = function() cancels = cancels + 1; return true end
    for _ = 1, 17 do
        handled, why = nets.update(spare, {}, false)
        check(handled and why == "move_to_base_storage", "a carrier making progress keeps walking")
        wallClock = wallClock + 10000
    end
    wallClock = wallClock + 10000
    handled, why = nets.update(spare, {}, false)
    check(handled and why == "fishing_net_kept" and cancels == 1 and #base.fishingNets == 0
        and slow:getModData().LF_FishingNetReturn == nil,
        "a return that is still walking after 3 minutes stops and keeps the net")
    SC.BaseWork.depositToStorage, SC.BaseWork.cancelHabitWithdrawal = priorDeposit, priorCancel
end

-- The camp holds two nets. A third is never set while both are out.
local function deployed(x)
    local row = {id="base:fish:net:" .. x .. ":34", zoneId="zone:fish", x=x, y=34, z=0, bx=x, by=35}
    local net = object()
    net:getModData().LF_FishingNetId = row.id
    tile(x, 34).net = net
    return row
end
dutyAngler, base.zones, water.net = true, {fishZone}, nil
supplies[first] = {net_item={item=item(first, "Base.FishingNet")}}
base.fishingNets = {deployed(40), deployed(41)}
local before = stockStarts
check(not nets.update(first, {}, true) and stockStarts == before, "two nets out: no third net")

-- Carriers who died or left camp no longer hold the camp's two places.
base.fishingNets = {
    {id="base:fish:net:40:34:gone", zoneId="zone:fish", x=40, y=34, z=0, bx=40, by=35, returner="gone-1"},
    {id="base:fish:net:41:34:gone", zoneId="zone:fish", x=41, y=34, z=0, bx=41, by=35, returner=spare.id},
}
residents[spare.id].duty = false
check(nets.update(first, {}, true) and state[first].spec.operation == "place" and stockStarts == before + 1
    and #base.fishingNets == 0, "rows of gone or off-duty carriers are pruned and the Angler sets a net")
residents[spare.id].duty = true
print("CAMP_FISHING_NETS_PASS checks=" .. tostring(checks))
