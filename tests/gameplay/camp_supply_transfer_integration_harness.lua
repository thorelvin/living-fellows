-- SPDX-License-Identifier: MIT
-- Real Logistics build fetch, Encounter, camp storage policy and inventory
-- transfer. The gameplay fixture supplies the native approach and loot pose.
local SC, F = LivingFellows, LivingFellows.TestFixture
local U, E, Life, Logistics = SC.GameplayUtil, SC.Encounter, SC.BaseLife, SC.Logistics
local checks, issues, serial = 0, {}, 0
local function check(value, message)
    checks = checks + 1
    assert(value, "camp supply transfer " .. checks .. ": " .. message)
end

local quiet = { immediateCount = 0, pressure = 0, threatCount = 0 }
local issueRequest, moveActor = E.takePlayerSupply, SC.Actor.setMovement
local function prepare(ctx, actor)
    F.clock = F.clock + 10
    return Logistics.prepareBuild(actor, ctx.centre, quiet, "walk")
end

-- Keep actual GameplayUtil interaction-side validation. The request fixture
-- returns an accepted native approach without teleporting the companion.
SC.Navigation.requestAny = function(actor, targets, _, intent)
    check(intent.action == "move_to_camp_storage" and intent.container == actor.supply.source
        and intent.item == actor.supply.hammer and #targets > 0, "a real approach addresses the exact item")
    actor.approach = targets[1]
    return true, "fixture_walking"
end
SC.Navigation.cancel = function(actor) actor.approach = nil return true end
SC.Actor.setMovement = function(actor, mode, intent)
    local accepted, reason = moveActor(actor, mode, intent)
    if accepted and intent.action == "loot_container" then
        check(intent.container == actor.supply.source and intent.item == actor.supply.hammer,
            "the native loot request retains its exact source and item")
        actor.visual = "active"
        actor.visualRequests = (actor.visualRequests or 0) + 1
    end
    return accepted, reason
end
SC.NativeActions = {
    visualStatus = function(actor, action)
        if action == "loot_container" then return actor.visual or "none" end
    end,
    clearVisual = function(actor)
        actor.visual = nil
        actor.visualCleared = (actor.visualCleared or 0) + 1
    end,
}
E.takePlayerSupply = function(actor, key, predicate, options)
    local ctx = assert(actor.supply)
    check(options.completeSearch == nil and options.beforeTransfer == nil,
        "the build supply caller uses the default search mode")
    if key == "build_hammer" then
        options.beforeTransfer = function(item, source, destination)
            ctx.callbackCalls = ctx.callbackCalls + 1
            ctx.callbackOrder = ctx.callbackOrder .. "receipt,"
            check(item == ctx.hammer and source == ctx.source and destination == actor.inventory
                and U.inventoryContains(source, item) and not U.inventoryContains(destination, item)
                and source.removeCalls == nil, "receipt is offered the exact slot before the debit")
            return true
        end
    end
    return issueRequest(actor, key, predicate, options)
end

local function fixture(case)
    serial = serial + 1
    Life.reset()
    E.reset()
    local x = 2 + ((serial - 1) % 3) * 18
    local y = 2 + math.floor((serial - 1) / 3) * 18
    LosUtil.openGround(x, y, 12)
    local centre = F.cell:getGridSquare(x, y, 0)
    check(Life.create(centre, "Supply transfer " .. case), "establish the marked camp")
    local hammer = F.item("Base.Hammer", "Weapon", { tags = { Hammer = true } })
    local otherItem = F.item("Base.Sheet", "Item")
    local source, shelf = F.containerObject(F.cell:getGridSquare(x + 5, y, 0), { hammer, otherItem })
    function shelf:getObjectIndex()
        for index, object in ipairs(self.square.objects) do
            if object == self then return index - 1 end
        end
        return -1
    end
    local okay, row = Life.registerStorage(shelf, "tools")
    check(okay == true and Life.resolveContainer(row) == source, "register the exact tools shelf")
    local ctx = { label = case, centre = centre, shelf = shelf, source = source, row = row,
        hammer = hammer, sourceOther = otherItem, callbackCalls = 0, callbackOrder = "", nativeChecks = 0 }
    function source:isRemoveItemAllowed(item)
        check(item == ctx.hammer, "native removal sees the exact hammer")
        ctx.nativeChecks = ctx.nativeChecks + 1
        ctx.callbackOrder = ctx.callbackOrder .. "native,"
        return true
    end
    local function companion(suffix, dy)
        local spare = F.item("Base.RippedSheets", "Item")
        local actor = F.actor("sc-supply-" .. serial .. "-" .. suffix, x, y + dy,
            { inventory = F.inventory({ spare }) })
        actor.supply, actor.nativeOriginal = ctx, spare
        F.registry[actor.id] = actor
        return actor
    end
    ctx.first, ctx.second = companion("first", 0), companion("second", 1)
    return ctx
end

local function liveChange(ctx, kind)
    local id = ctx.row.id
    if kind == "withdrawals" then ctx.row.withdrawals = false
    elseif kind == "memorial" then check(Life.setStorageCategory(id, "memorial"), "set memorial storage")
    elseif kind == "unmark" then check(Life.removeStorage(id), "remove the exact storage mark")
    elseif kind == "reserve" then check(Life.setReserve(id, "Base.Hammer", 1), "reserve the only hammer") end
    local allowed = E.mayTakeFrom(ctx.source)
    if kind == "reserve" then
        check(allowed and Life.availableCountExact(ctx.row, "Base.Hammer") == 0, "the live reserve protects the hammer")
    else
        check(not allowed, "the live camp policy now refuses withdrawals")
    end
end

local function restoreAccess(ctx, kind)
    if kind == "withdrawals" then ctx.row.withdrawals = true
    elseif kind == "memorial" then check(Life.setStorageCategory(ctx.row.id, "tools"), "give the shelf its original mark")
    elseif kind == "unmark" then
        local marked, row = Life.registerStorage(ctx.shelf, "tools")
        check(marked, "put a new camp mark on the same container")
        ctx.row = row
    elseif kind == "reserve" then check(Life.setReserve(ctx.row.id, "Base.Hammer", 0), "release the reserve") end
    check(E.mayTakeFrom(ctx.source), "the player reopened access")
end

local function attempt(kind, phase)
    local ctx = fixture(kind and kind .. "/" .. phase or "unchanged")
    local first, second = ctx.first, ctx.second
    local ready, busy, reason = prepare(ctx, first)
    check(not ready and busy and reason == "fixture_walking" and first.approach,
        ctx.label .. " first companion reserves the source during the walk: " .. tostring(reason))
    local _, waiting, occupied = prepare(ctx, second)
    check(waiting and occupied == "camp_supply_reserved" and not second.approach,
        ctx.label .. " second companion is held off by the actual container lease")
    if phase == "walk" then
        liveChange(ctx, kind)
        local _, following, status = prepare(ctx, first)
        check(following and status == "fixture_walking", "permission is checked at transfer, after the walk")
    end
    first.square = assert(first.approach)
    local _, animating, pose = prepare(ctx, first)
    check(animating and pose == "camp_supply_looting" and first.visual == "active" and not first.approach
        and ctx.callbackCalls == 0 and ctx.source.removeCalls == nil,
        ctx.label .. " actual fetch waits on the native loot pose while holding the item")
    if phase == "visual" then
        liveChange(ctx, kind)
        local _, stillAnimating, status = prepare(ctx, first)
        check(stillAnimating and status == "camp_supply_looting", "an active visual has not reached the transfer boundary")
    end
    first.visual = "completed"
    local built, pending, status = prepare(ctx, first)
    local debit = ctx.source.removeCalls or 0
    local sourceItems, ownerItems = ctx.source.items, first.inventory.items
    if kind then
        local untouched = status == "camp_supply_access_changed" and not built and not pending
            and ctx.callbackCalls == 0 and ctx.nativeChecks == 0 and debit == 0
            and #sourceItems == 2 and sourceItems[1] == ctx.hammer and sourceItems[2] == ctx.sourceOther
            and #ownerItems == 1 and ownerItems[1] == first.nativeOriginal
            and ctx.hammer:getContainer() == ctx.source
        if not untouched then
            issues[#issues + 1] = ctx.label .. " status=" .. tostring(status) .. " debit=" .. debit
                .. " native=" .. ctx.nativeChecks .. " receipt=" .. ctx.callbackCalls
        end
        local _, _, again = prepare(ctx, first)
        check(again ~= "camp_supply_taken" and debit == (ctx.source.removeCalls or 0),
            ctx.label .. " polling after settlement does not debit again")
        restoreAccess(ctx, kind)
    else
        check(not built and pending and status == "camp_supply_taken"
            and ctx.callbackCalls == 1 and ctx.nativeChecks == 1 and ctx.callbackOrder == "native,receipt,"
            and debit == 1 and #sourceItems == 1 and sourceItems[1] == ctx.sourceOther
            and #ownerItems == 2 and ownerItems[1] == first.nativeOriginal and ownerItems[2] == ctx.hammer
            and ctx.hammer:getContainer() == first.inventory,
            "unchanged source gives the exact item to the real preferred destination with one debit")
        local _, _, again = prepare(ctx, first)
        check(again == "companion needs one plank" and ctx.callbackCalls == 1 and ctx.source.removeCalls == 1,
            "replaying the original fetch advances to the next supply without another debit")
    end
    check(first.visual == nil and first.visualRequests == 1 and first.visualCleared == 1,
        ctx.label .. " releases the native pose after one confirmed completion")
    check(#second.inventory.items == 1 and second.inventory.items[1] == second.nativeOriginal,
        ctx.label .. " the other worker's inventory has not changed")
    if not U.inventoryContains(ctx.source, ctx.hammer) then
        ctx.hammer = F.item("Base.Hammer", "Weapon", { tags = { Hammer = true } })
        ctx.source:AddItem(ctx.hammer)
        U.touchInventoryIndex(ctx.source)
    end
    local _, secondBusy, nextStatus = prepare(ctx, second)
    check(secondBusy and nextStatus == "fixture_walking" and second.approach,
        ctx.label .. " the second companion can immediately reserve the reopened container")
    check(E.cancelPlayerSupply(second) and debit == (ctx.source.removeCalls or 0),
        ctx.label .. " the new reservation does not repeat the source debit")
end

attempt()
for _, kind in ipairs({ "withdrawals", "memorial", "unmark", "reserve" }) do
    for _, phase in ipairs({ "walk", "visual" }) do attempt(kind, phase) end
end
if #issues > 0 then
    error("storage revocations failed=" .. #issues .. "\n" .. table.concat(issues, "\n"))
end
SC_TEST_REPORT = "CAMP_SUPPLY_TRANSFER_INTEGRATION_PASS cases=9 checks=" .. checks
