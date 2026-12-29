-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local F, U, Needs, Life = SC.TestFixture, SC.GameplayUtil, SC.Needs, SC.BaseLife
local checks, serial = 0, 0
local failures = {}
local function check(value, message)
    checks = checks + 1
    if not value then failures[#failures + 1] = message end
end

local setMovement = SC.Actor.setMovement
function SC.Actor.setMovement(actor, mode, intent)
    if intent.action == "eat_food" then
        if actor.eatRefusal then return false, actor.eatRefusal end
        actor.eating = intent.item
        actor.needsKind = "eat"
        return true, "eating"
    end
    if intent.action == "loot_container" then
        actor.visual = { item = intent.item, container = intent.container }
        return true, "looting"
    end
    return setMovement(actor, mode, intent)
end

SC.NativeActions = {
    needsStatus = function(actor)
        return actor.needsKind ~= nil and not actor.needsFinished, actor.needsKind
    end,
    finishNeeds = function(actor)
        if actor.opening then
            actor.opening.finished = true
            actor.opening = nil
        end
        actor.needsKind, actor.needsFinished = nil, nil
        return true
    end,
    openMealTin = function(actor, meal, _, tool, _, valid)
        actor.attemptedTin, actor.attemptedTool = meal.item, tool
        if not valid() or not SC.PersonalItems.ownedBy(meal.item, actor)
            or tool and not SC.PersonalItems.ownedBy(tool, actor) then
            return false, "invalid_native_inputs"
        end
        actor.opening, actor.openingTool, actor.needsKind = meal, tool, "open_tin"
        return true
    end,
    cancelNeeds = function(actor)
        if actor.opening then actor.opening.finished, actor.opening = false, nil end
        actor.needsKind, actor.needsFinished = nil, nil
        return true
    end,
    visualToken = function(actor) return actor.visual end,
    visualStatus = function(actor)
        return actor.visual and (actor.visual.complete and "completed" or "active") or "none"
    end,
    visualCompleted = function(_, token) return token.complete == true end,
    clearVisual = function(actor) actor.visual = nil end,
    cancelVisualOwned = function(actor, token)
        if actor.visual == token then actor.visual = nil end
        return true
    end,
}
SC.NativeHabitActions = { tinAccepts = function() return true end }

-- The walking request models the engine accepting a route. Tests can move the
-- actor to its end or keep the same position while time advances.
SC.Navigation.requestAny = function(actor, targets)
    actor.approach = assert(targets[1])
    return true, "walking"
end
SC.Navigation.cancel = function(actor) actor.approach = nil return true end

local quiet = { immediateCount = 0, pressure = 0, threatCount = 0 }
local duty = { recruited = true, order = "base_duty" }
local function runtime(actor)
    return SC.Registry.byId(actor.id).runtime
end
local function assess(actor)
    return Needs.assess(actor, runtime(actor))
end
local function advance(actor, elapsed)
    F.clock = F.clock + (elapsed or 100)
    return Needs.update(actor, F.player, runtime(actor))
end
local function untilReady(actor, predicate)
    local latest
    for _ = 1, 20 do
        local _, reason = advance(actor)
        latest = reason
        if predicate(actor, reason) then return end
        if actor.approach then actor.square = actor.approach end
        if actor.visual then actor.visual.complete = true end
    end
    error("fixture did not reach expected state: " .. tostring(latest))
end

local function stock(x, y, category, items)
    local container, object = F.containerObject(F.cell:getGridSquare(x, y, 0), items)
    function object:getObjectIndex()
        for index, candidate in ipairs(self.square.objects) do
            if candidate == self then return index - 1 end
        end
        return -1
    end
    local marked, row = Life.registerStorage(object, category)
    assert(marked, tostring(row))
    return { row = row, container = container, object = object }
end

local function food(name)
    local item = F.item(name, "Food", { hungerChange = -.3 })
    function item:isFresh() return true end
    function item:getOffAge() return 5 end
    return item
end

local function tin()
    local item = F.item("Base.TinnedBeans", "Food")
    function item:getOpeningRecipe() return "OpenCannedFood" end
    return item
end

local function opener()
    return F.item("Base.P38", "Item", { tags = { ["base:canopener"] = true } })
end

local function fixture(carried)
    Life.reset()
    SC.Encounter.reset()
    SC.Registry.reset()
    serial = serial + 1
    local x, y = -46 + ((serial - 1) % 7) * 16, 2 + math.floor((serial - 1) / 7) * 16
    -- The fixture cell ends at y = 55. Continue on unused rows below zero.
    if y > 55 then y = 50 - y end
    LosUtil.openGround(x, y, 10)
    local actor = F.actor("sc-meal-borrower-" .. serial, x, y, { inventory = F.inventory(carried) })
    local record = assert(SC.Registry.register(actor, { recruited = true, state = { order = { current = "base_duty" } } }))
    record.runtime.snapshot = quiet
    F.player.square = actor.square
    actor.hunger = .76
    assert(Life.create(actor.square, "Tin meal camp"))
    return actor, record.state.downtime, x, y
end

local function borrow()
    local sealed, tool = tin(), opener()
    local actor, downtime, x, y = fixture()
    local shelf = stock(x + 2, y, "tools", { tool })
    stock(x, y + 2, "food", { sealed })
    untilReady(actor, function(_, reason) return reason == "tin_tool_borrowed" end)
    assert(downtime.tinLoan and tool:getContainer() == actor.inventory, "exact borrowed tool in the inventory")
    return actor, downtime, shelf, sealed, tool, x, y
end

do
    local actor, saved, shelf, sealed, tool, x, y = borrow()
    local other = F.actor("sc-other-resident", x, y + 1)
    assert(SC.Registry.register(other, { recruited = true }))
    check(SC.WorkTransport.isCargoProtected(tool, other, "needs_consume")
        and SC.PersonalItems.isProtected(tool, other, "needs_consume"), "other companion cannot use the loan for needs")
    check(SC.WorkTransport.isCargoProtected(tool, other, "work_gather")
        and SC.PersonalItems.isProtected(tool, other, "work_gather"), "other companion cannot haul the loan")
    check(SC.WorkTransport.isCargoProtected(tool, actor, "work_gather")
        and SC.PersonalItems.isProtected(tool, actor, "work_gather"), "borrower cannot haul their loan")
    for _ = 1, 15 do
        advance(actor)
        if actor.opening then break end
        if actor.approach then actor.square = actor.approach end
        if actor.visual then actor.visual.complete = true end
    end
    check(actor.opening and actor.opening.item == sealed and actor.openingTool == tool,
        "borrower can open the exact tin with the loan under the real custody policy")
    if actor.opening then
        actor.inventory:Remove(sealed)
        local output = food("Base.TinnedBeansOpen")
        actor.inventory:AddItem(output)
        actor.opening.openedFood, actor.needsFinished = output, true
        actor.eatRefusal = "action_pacing:open_tin"
        local handled, reason = advance(actor)
        local stillHandled, stillWaiting = advance(actor, 500)
        check(handled and stillHandled and reason == actor.eatRefusal and stillWaiting == actor.eatRefusal
            and actor.eating == nil and saved.tinLoan and not assess(actor).tinReturnDue,
            "pacing after opening keeps the meal and the loan")
        actor.eatRefusal = nil
        advance(actor)
        check(actor.eating == output and tool:getContainer() == actor.inventory,
            "the opened food is eaten on the first available pulse")
        actor.inventory:Remove(output)
        actor.hunger, actor.needsFinished = .25, true
        untilReady(actor, function() return tool:getContainer() == shelf.container end)
        check(saved.tinLoan == nil and tool:getModData().LF_MealTinLoan == nil,
            "real storage deposit repays the exact loan and clears its custody mark")
    end
end

-- Eat one borrowed-opener tin. The caller sets the hunger it leaves behind.
local function eatFirstTin(actor, sealed)
    untilReady(actor, function() return actor.opening ~= nil end)
    assert(actor.opening.item == sealed, "the first tin is opened")
    actor.inventory:Remove(sealed)
    local output = food("Base.TinnedBeansOpen")
    actor.inventory:AddItem(output)
    actor.opening.openedFood, actor.needsFinished = output, true
    advance(actor)
    assert(actor.eating == output, "the first tin is eaten")
    actor.inventory:Remove(output)
    actor.eating, actor.needsFinished = nil, true
end

do
    local actor, saved, shelf, sealed, tool = borrow()
    local second = tin()
    actor.inventory:AddItem(second)
    eatFirstTin(actor, sealed)
    actor.hunger = .7
    local returned = false
    for _ = 1, 20 do
        advance(actor)
        returned = returned or tool:getContainer() ~= actor.inventory or runtime(actor).needs.tinReturn ~= nil
        if actor.opening then break end
        if actor.approach then actor.square = actor.approach end
        if actor.visual then actor.visual.complete = true end
    end
    check(not returned and actor.opening and actor.opening.item == second and actor.openingTool == tool,
        "a companion who is still hungry opens the next tin before returning the opener")
    if actor.opening then
        actor.inventory:Remove(second)
        actor.opening.openedFood, actor.needsFinished = nil, true
        actor.hunger = .7
        untilReady(actor, function() return tool:getContainer() == shelf.container end)
        check(saved.tinLoan == nil, "a hungry companion with no food left returns the opener")
    end
end

for _, danger in ipairs({ { immediateCount = 1, pressure = 0, threatCount = 1 },
    { immediateCount = 0, pressure = 1.5, threatCount = 2 } }) do
    local actor, saved, _, sealed, tool = borrow()
    untilReady(actor, function() return actor.opening ~= nil end)
    check(not Needs.tinInterrupted(actor, SC.Commands.peek(actor), quiet), "a calm camp lets the opening go on")
    runtime(actor).snapshot = danger
    local _, reason = advance(actor)
    check(reason == "needs_unsafe" and actor.opening == nil and actor.needsKind == nil,
        "danger stops the opening")
    check(sealed:getContainer() == actor.inventory and tool:getContainer() == actor.inventory and saved.tinLoan,
        "a stopped opening keeps the tin sealed and the opener on loan")
end

do
    local actor, _, _, _, tool, x, y = borrow()
    local other = F.actor("sc-heir", x, y + 1)
    assert(SC.Registry.register(other, { recruited = true }))
    check(SC.WorkTransport.isCargoProtected(tool, other, "work_gather"), "a living borrower keeps the opener")
    actor.dead = true
    check(not SC.WorkTransport.isCargoProtected(tool, other, "work_gather"),
        "a dead borrower's opener is free for the others")
end

do
    -- Storing orders or trust rebuilds the companion's saved state.
    local actor, saved, shelf, _, tool = borrow()
    local itemId = saved.tinLoan.itemId
    local lines = {}
    for index = 1, 2048 do lines[index] = "media-" .. index end
    saved.mediaLines, saved.nextPeeHour, saved.lastShowerHour = lines, 4.5, 2
    saved.smokingHabit, saved.nextSmokeHour = "former", 8
    saved.drinkingHabit, saved.nextDrinkHour = "recovery", 24
    SC.Commands.adjustRelationship(actor, 1, 0)
    local kept = SC.Registry.byId(actor.id).state.downtime
    check(kept ~= saved, "the relationship change rebuilt the saved state")
    check(kept.tinLoan and kept.tinLoan.itemId == itemId and kept.tinLoan.sourceId == shelf.row.id,
        "a change of trust keeps the borrowed opener on record")
    for key, value in pairs(saved) do
        if key ~= "facts" and key ~= "lastCompleted" then
            check(kept[key] == value, "a change of trust lost or replaced downtime field " .. key)
        end
    end
    actor.hunger = 0
    Needs.reset(actor)
    untilReady(actor, function() return tool:getContainer() == shelf.container end)
end

do
    local actor, saved, _, sealed = borrow()
    eatFirstTin(actor, sealed)
    -- Needs are sampled at intervals, so the clock moves between readings.
    actor.hunger, actor.thirst, F.clock = 0, .95, F.clock + 10000
    Needs.updateRates(actor, runtime(actor))
    check(not assess(actor).tinReturnDue, "a very thirsty companion drinks before returning the opener")
    actor.thirst, F.clock = .1, F.clock + 10000
    Needs.updateRates(actor, runtime(actor))
    check(saved.tinLoan and assess(actor).tinReturnDue, "the opener is due again after drinking")
end

do
    local actor, _, x, y = fixture()
    local meal = food("Base.Apple")
    stock(x + 1, y, "fresh_food", { meal })
    untilReady(actor, function(_, reason) return reason == "camp_supply_taken" end)
    actor.eatRefusal = "action_pacing:loot_container"
    local handled, reason = advance(actor)
    local stillHandled, stillWaiting = advance(actor, 500)
    check(handled and stillHandled and reason == actor.eatRefusal and stillWaiting == actor.eatRefusal,
        "pacing after fetching prepared food keeps the needs work active")
    actor.eatRefusal = nil
    advance(actor)
    check(actor.eating == meal, "fetched prepared food is eaten on the first available pulse")
end

local function readyToReturn()
    local actor, saved, shelf, _, tool, x, y = borrow()
    actor.hunger = .25
    -- A reload preserves the loan and exact inventory while clearing the meal.
    Needs.reset(actor)
    return actor, saved, shelf, tool, x, y
end

do
    local actor, saved, shelf, tool = readyToReturn()
    local bag = F.item("Base.Bag_Schoolbag", "Container", { nestedInventory = F.inventory() })
    function bag.nestedInventory:getContainingItem() return bag end
    actor.inventory:AddItem(bag)
    actor.inventory:Remove(tool)
    bag.nestedInventory:AddItem(tool)
    check(SC.WorkTransport.isCargoProtected(tool, actor, "work_gather"),
        "a bagged opener is still on loan")
    for _ = 1, 10 do
        if actor.approach then actor.square = actor.approach end
        if actor.visual then actor.visual.complete = true end
        advance(actor)
    end
    check(tool:getContainer() == shelf.container and saved.tinLoan == nil
        and tool:getModData().LF_MealTinLoan == nil, "the exact borrowed opener returns from a carried bag")
end

do
    local actor, saved, _, tool = readyToReturn()
    local playerInventory = F.inventory()
    actor.inventory:Remove(tool)
    playerInventory:AddItem(tool)
    advance(actor)
    check(saved.tinLoan == nil, "taking an opener clears the borrower's receipt")
    playerInventory:Remove(tool)
    actor.inventory:AddItem(tool)
    check(not SC.WorkTransport.isCargoProtected(tool, actor, "work_gather"),
        "an old mark cannot reserve the opener again after its receipt has cleared")
end

for _, problem in ipairs({ "full", "closed", "unmarked", "moved" }) do
    local actor, saved, shelf, tool, x, y = readyToReturn()
    local alternate = stock(x - 2, y, "tools", {})
    if problem == "full" then shelf.container.capacity = 0
    elseif problem == "closed" then shelf.row.deposits = false
    elseif problem == "unmarked" then assert(Life.removeStorage(shelf.row.id))
    else
        local objects = shelf.object.square.objects
        for index = #objects, 1, -1 do
            if objects[index] == shelf.object then table.remove(objects, index) end
        end
    end
    advance(actor)
    check(saved.tinLoan and saved.tinLoan.sourceId == alternate.row.id,
        problem .. " Tools shelf retargets the saved loan before deposit")
    for _ = 1, 5 do
        if actor.approach then actor.square = actor.approach end
        if actor.visual then actor.visual.complete = true end
        advance(actor)
    end
    check(saved.tinLoan == nil and tool:getContainer() == alternate.container,
        problem .. " Tools shelf repays to the exact alternate shelf")
end

local function assertBackoff(actor, saved, tool, problem)
    check(saved.tinLoan and tool:getContainer() == actor.inventory
        and not assess(actor).tinReturnDue, problem .. " keeps the loan and defers return immediately")
    local jobContinues = true
    for _, elapsed in ipairs({ 10000, 169999 }) do
        F.clock = F.clock + elapsed
        local needs = assess(actor)
        local candidates = SC.Decision._evaluateForTests(actor, F.player, quiet, duty, {}, needs, {}, F.clock)
        local nextWork = SC.Decision._selectWithHysteresisForTests({}, candidates, F.clock)
        jobContinues = jobContinues and not needs.tinReturnDue and nextWork and nextWork.kind == "base_work"
    end
    check(jobContinues, problem .. " leaves camp work selected for the full backoff")
    F.clock = F.clock + 1
    local due = assess(actor)
    check(due.tinReturnDue, problem .. " can be retried at three minutes")
    local candidates = SC.Decision._evaluateForTests(actor, F.player, quiet, duty, {}, due, {}, F.clock)
    local nextWork = SC.Decision._selectWithHysteresisForTests({}, candidates, F.clock)
    check(nextWork and nextWork.kind == "needs", problem .. " puts the return ahead of camp work when it is due")
    check(nextWork and nextWork.score >= 77, problem .. " weighs the return like a camp job given to them by name")
end

for _, problem in ipairs({ "full", "closed", "unloaded", "unmarked", "unreachable", "walk timeout" }) do
    local actor, saved, shelf, tool, x, y = readyToReturn()
    -- A shelf that is only unloaded is waited for, also with another one near.
    if problem == "unloaded" then stock(x - 2, y, "tools", {}) end
    assert(Life.assign(actor.id, "builder", true))
    assert(Life.enqueueJob({ type = "maintain", assignedId = actor.id, target = {} }))
    local restoreSquare
    if problem == "full" then shelf.container.capacity = 0
    elseif problem == "closed" then shelf.row.deposits = false
    elseif problem == "unloaded" then
        restoreSquare = F.cell.getGridSquare
        function F.cell:getGridSquare(sx, sy, sz)
            if sx == shelf.row.x and sy == shelf.row.y and sz == shelf.row.z then return nil end
            return restoreSquare(self, sx, sy, sz)
        end
    elseif problem == "unmarked" then assert(Life.removeStorage(shelf.row.id))
    else
        actor.square = F.cell:getGridSquare(x - 4, y, 0)
        if problem == "unreachable" then
            for dx = -1, 1 do
                for dy = -1, 1 do
                    F.cell:getGridSquare(shelf.row.x + dx, y + dy, 0).solid = true
                end
            end
        else
            actor.square = shelf.object.square
            advance(actor)
            assert(actor.visual, "return pose before displacement")
            actor.square = F.cell:getGridSquare(x - 4, y, 0)
            advance(actor)
            assert(actor.approach, "return route after displacement")
            advance(actor, 29999)
            check(assess(actor).tinReturnDue and actor.approach,
                "walk timeout still lets a pending route run before thirty seconds")
            advance(actor, 1)
            check(not actor.visual and not actor.approach and not runtime(actor).needs.tinReturn,
                "walk timeout releases the exact pose, route and return state")
        end
    end
    if problem ~= "walk timeout" then advance(actor) end
    if restoreSquare then F.cell.getGridSquare = restoreSquare end
    assertBackoff(actor, saved, tool, problem)
    if problem == "closed" then
        advance(actor)
        check(not assess(actor).tinReturnDue, "second blocked return starts a fresh backoff")
        Needs.reset(actor)
        check(assess(actor).tinReturnDue, "reloading allows an immediate retry of the saved loan")
    end
end

for _, added in ipairs({ "tin", "opener" }) do
    local sealed, tool = tin(), opener()
    local bag = F.item("Base.Bag_Schoolbag", "Container", { nestedInventory = F.inventory() })
    function bag.nestedInventory:getContainingItem() return bag end
    local actor = fixture({ bag, added == "tin" and tool or sealed })
    untilReady(actor, function(_, reason) return reason == "safe_food_unavailable" end)
    bag.nestedInventory:AddItem(added == "tin" and sealed or tool)
    advance(actor, 2000)
    for _ = 1, 6 do
        if actor.opening then break end
        advance(actor)
    end
    check(actor.opening and actor.opening.item == sealed and actor.openingTool == tool,
        "new nested " .. added .. " is usable after the two-second inventory cache expires")
end

for _, replaced in ipairs({ "tin", "opener" }) do
    local sealed, tool = tin(), opener()
    local old = replaced == "tin" and sealed or tool
    local bag = F.item("Base.Bag_Schoolbag", "Container", { nestedInventory = F.inventory({ old }) })
    function bag.nestedInventory:getContainingItem() return bag end
    local actor = fixture({ bag, replaced == "tin" and tool or sealed })
    advance(actor)
    bag.nestedInventory:Remove(old)
    local replacement = replaced == "tin" and tin() or opener()
    bag.nestedInventory:AddItem(replacement)
    for _ = 1, 7 do
        if actor.opening then break end
        advance(actor)
    end
    check(actor.opening and (replaced == "tin" and actor.opening.item == replacement
        or replaced == "opener" and actor.openingTool == replacement),
        "removed nested " .. replaced .. " is replaced immediately without staging the stale item")
end

-- Let both withdrawals take multiple beats with no clean water in reach.
-- The tool and the tin have distinct keys and exact custody receipts.
SC.NativeHabitActions.tinSurface = function(actor) return actor.square end
for _, kind in ipairs({ "opener", "knife" }) do
    local sealed = tin()
    local tool = kind == "opener" and opener()
        or F.item("Base.KitchenKnife", "Weapon", { tags = { ["base:sharpknife"] = true } })
    local actor, saved, x, y = fixture()
    actor.hunger, actor.thirst = 0.90, 0.90
    local tools = stock(x + 2, y, "tools", { tool })
    local meals = stock(x, y + 2, "food", { sealed })
    local toolKey = "needs_tin_" .. kind
    local mealKey = kind == "opener" and "needs_tin_2.5" or "needs_tin_4"
    local info = assess(actor)
    check(info.hungerEmergency and info.thirstEmergency, kind .. " starts with both needs urgent")
    local pickups, exact = 0, true
    for _ = 1, 30 do
        advance(actor)
        if actor.opening then break end
        if actor.approach then actor.square = actor.approach end
        if actor.visual then
            pickups = pickups + 1
            local supply = SC.Encounter.peek(actor).supply
            local expected = pickups == 1 and toolKey or mealKey
            exact = exact and supply and supply.key == expected
                and actor.visual.item == (pickups == 1 and tool or sealed)
                and actor.visual.container == (pickups == 1 and tools.container or meals.container)
            actor.visual.complete = true
        end
    end
    check(exact and pickups == 2, kind .. " retrieves the tool and the tin exactly once under emergency thirst")
    check(saved.tinLoan and saved.tinLoan.sourceId == tools.row.id and tool:getContainer() == actor.inventory
        and sealed:getContainer() == actor.inventory, kind .. " has exact loan and tin custody")
    check(actor.opening and actor.opening.item == sealed and actor.openingTool == tool,
        kind .. " opens the retrieved tin under emergency thirst")
end

-- A return uses BaseWork's deposit token, not an Encounter withdrawal.
-- Model the two phases reported by the native queue to the real Decision poll.
SC.NativeActions.activityStatus = function(actor)
    if not actor.visual then return "none" end
    return actor.visual.complete and "result_pending" or "active", "visual", "loot_container"
end
SC.NativeActions.interruptOwnedActivity = function(actor, reason)
    actor.interrupted = reason
    actor.visual.scCancelled = true
    return SC.NativeActions.cancelVisualOwned(actor, actor.visual)
end

local function dryReturn()
    local actor, saved, shelf, sealed, tool = borrow()
    actor.thirst = .90
    eatFirstTin(actor, sealed)
    actor.hunger, F.clock = .25, F.clock + 10000
    Needs.updateRates(actor, runtime(actor))
    untilReady(actor, function() return actor.visual ~= nil end)
    local info = assess(actor)
    assert(info.tinReturnDue and info.thirstEmergency and not info.hungry
        and actor.visual.item == tool and actor.visual.container == shelf.container,
        "expected the return of the opener after eating without water")
    return actor, saved, shelf, tool, actor.visual
end

local function pollReturn(actor, snapshot, medical)
    return SC.Decision._holdOwnedActivityOrPacingForTests(actor, F.player, snapshot or quiet,
        medical or {}, assess(actor), duty, {}, F.clock, runtime(actor))
end

do
    local actor, saved, shelf, tool, token = dryReturn()
    local held, _, transfer = pollReturn(actor)
    check(held and transfer and actor.visual == token and not actor.interrupted and not token.scCancelled,
        "emergency thirst must not interrupt the active opener return")
    if actor.visual == token then
        local state = Needs.peek(actor)
        local task = state.tinReturn
        local visual = task.storageTransferVisual
        local function owns()
            return Needs.ownsTinReturn(actor, "visual", "loot_container")
        end
        local function reject(object, key, value, reason)
            local prior = object[key]
            object[key] = value
            check(not owns(), "return must reject " .. reason)
            object[key] = prior
        end
        check(owns() and not Needs.ownsTinReturn(actor, "traversal", "loot_container")
            and not Needs.ownsTinReturn(actor, "visual", "read_book"), "only the exact return action is protected")
        reject(actor, "visual", { item = tool, container = shelf.container }, "a foreign visual token")
        reject(U.modData(actor), "SC_CommandSerial", (visual.commandSerial or 0) + 1, "a new command")
        reject(task, "failure", "interrupted", "a failing return")
        reject(visual, "take", true, "a withdrawal")
        reject(visual, "actor", F.player, "another actor")
        reject(visual, "destination", F.inventory(), "a different destination")
        reject(visual, "source", F.inventory(), "a different source")
        reject(state, "tinTool", opener(), "a different tool")
        reject(saved.tinLoan, "itemId", "other-item", "a changed item receipt")
        reject(saved.tinLoan, "sourceId", "other-shelf", "a changed shelf receipt")
        reject(saved, "tinLoan", nil, "a missing receipt")
        actor.inventory:Remove(tool)
        local other = F.inventory()
        other:AddItem(tool)
        reject(visual, "source", other, "a source no longer carried by the borrower")
        other:Remove(tool)
        actor.inventory:AddItem(tool)
        check(owns() and actor.visual == token and not actor.interrupted, "ownership checks leave the return intact")
        token.complete = true
        check(not pollReturn(actor) and actor.visual == token and not actor.interrupted,
            "the completed return must reach Needs without cancellation")
        local _, reason = advance(actor)
        check(reason == "base_supply_returned" and not actor.visual and not token.scCancelled
            and tool:getContainer() == shelf.container and saved.tinLoan == nil
            and tool:getModData().LF_MealTinLoan == nil, "one completed return settles the exact loan")
    end
end

for _, danger in ipairs({ "contact", "bleeding" }) do
    local actor, saved, shelf, tool, token = dryReturn()
    local snapshot = danger == "contact" and { immediateCount = 1 } or quiet
    local medical = danger == "bleeding" and { bleedingCount = 1 } or {}
    check(not pollReturn(actor, snapshot, medical) and actor.interrupted == "survival_priority"
        and token.scCancelled and not actor.visual and saved.tinLoan and tool:getContainer() == actor.inventory
        and not shelf.container:contains(tool), danger .. " still interrupts the opener return and preserves the loan")
end

if #failures > 0 then error(table.concat(failures, "\n")) end
SC_TEST_REPORT = "MEAL_TIN_LOAN_PASS checks=" .. checks
