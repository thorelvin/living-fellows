-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local fixture = assert(SC_TEST_DECISION_LOOP_FIXTURE)
local encounter, needs, native = SC.Encounter, SC.Needs, SC.NativeActions
local navTraversal, nativeTraversal = assert(SC.NavTraversal), assert(SC.NativeTraversalActions)
local utility = SC.GameplayUtil
local failures = {}
local cases = 0

local function case(name, run)
    cases = cases + 1
    local ok, why = pcall(run)
    if not ok then failures[#failures + 1] = name .. ": " .. tostring(why) end
end

local function inventory(parent, items)
    local bin = { items = items }
    function bin:getParent() return parent end
    function bin:getItems() return self.items end
    function bin:contains(item)
        for _, value in ipairs(self.items) do if value == item then return true end end
        return false
    end
    return bin
end

Fluid = { Water = "Water", TaintedWater = "TaintedWater" }
local function supplyItem(drink)
    local item = { getFullType = function() return drink and "Base.WaterBottle" or "Base.Crisps" end }
    if drink then
        function item:getFluidContainer()
            return { getAmount = function() return 0.5 end, getCapacity = function() return 1 end,
                isEmpty = function() return false end, isTainted = function() return false end,
                isPoisonous = function() return false end, canPlayerEmpty = function() return true end,
                contains = function(_, fluid) return fluid == Fluid.Water end }
        end
    else
        function item:getHungerChange() return -0.15 end
        function item:isFresh() return true end
        function item:getOffAge() return 1000000000 end
    end
    return item
end

local function setup(drink, field)
    local c = fixture()
    local actor = c.actor
    local item = supplyItem(drink)
    local tile = { x = 1, y = 0, z = 0 }
    local shelf = { square = tile, x = tile.x, y = tile.y, z = tile.z }
    local bin = inventory(shelf, { item })
    local bag = inventory(actor, {})
    function shelf:getContainer() return bin end
    function actor:getInventory() return bag end
    function actor:setIsAiming() end
    local row = { x = 1, y = 0, z = 0, category = drink and "water" or "food" }
    local queue = { queue = {} }
    function queue:removeFromQueue(action)
        assert(self.current == action)
        self.queue[1], self.current = nil, nil
    end
    function actor:isCompanionActionStartPending(action)
        return queue.current ~= nil and queue.current.action == action
    end
    ISBaseTimedAction = {
        derive = function(self) return setmetatable({}, { __index = self }) end,
        new = function(self, character) return setmetatable({ character = character, action = {} }, { __index = self }) end,
        isStarted = function() return false end,
        forceStop = function(self) self.forcedStop = true end,
    }
    ISTimedActionQueue = {
        getTimedActionQueue = function() return queue end,
        add = function(action)
            c.pickups = (c.pickups or 0) + 1
            queue.current, queue.queue[1] = action, action
        end,
    }
    c.commands.order = field and "follow" or "base_duty"
    c.stats = { HUNGER = drink and 0.2 or 0.90, THIRST = drink and 0.90 or 0.2, FATIGUE = 0.2 }
    c.atShelf = true
    c:set("BaseLife.isInside", not field)
    c:set("BaseLife.storageRows", field and {} or { row })
    c:set("BaseLife.resolveContainer", bin)
    c:set("BaseLife.storageReserve", 0)
    c:spy("GameplayUtil.characterStatValue", function(_, stat) return c.stats[stat] end)
    c:spy("GameplayUtil.gridSquare", function(x, y, z)
        if x == tile.x and y == tile.y and z == tile.z then return tile end
    end)
    c:spy("GameplayUtil.squareObjects", function(square, visit)
        if square == tile then visit(shelf) end
    end)
    c:spy("GameplayUtil.modData", function(value)
        value.modData = value.modData or {}
        return value.modData
    end)
    c:spy("GameplayUtil.directInteractionAccess", function(_, object)
        assert(object == shelf)
        return c.atShelf, { tile }
    end)
    c:spy("GameplayUtil.transferItemVerified", function(from, to, exact)
        assert(from == bin and to == bag and from.items[1] == exact)
        c.transfers = (c.transfers or 0) + 1
        table.remove(from.items, 1)
        to.items[#to.items + 1] = exact
        return true
    end)
    c:spy("GameplayUtil.move", function(subject, mode, intent)
        if intent.action == "open_window" or intent.action == "climb_window" then
            return SC.NativeTraversalActions.window(subject, intent.action, intent, { directNative = true })
        end
        if intent.action == "loot_container" then
            return native.dispatch(subject, mode, intent, { directNative = true })
        end
        c.consumption = intent
        return true, intent.action
    end)
    setmetatable(SC.GameplayUtil, { __index = utility })
    SC.Encounter, SC.NativeActions, SC.NativeTraversalActions = encounter, native, nativeTraversal
    SC.Needs = setmetatable({ updateRates = SC.Needs.updateRates }, { __index = needs })
    if field then encounter.markPlayerOpened(bin) end
    c.item, c.bin, c.bag, c.shelf, c.queue = item, bin, bag, shelf, queue

    function c:step()
        self.current = self.current + 130
        return self:beat("needs withdrawal")[3]
    end
    function c:startPickup()
        local reason
        for _ = 1, 4 do
            reason = self:step()
            if self.queue.current then break end
        end
        local phase, owner, action = native.activityStatus(self.actor)
        assert(phase == "active" and owner == "visual" and action == "loot_container",
            "real loot visual was not started: " .. tostring(reason))
        assert(encounter.peek(self.actor).supply.phase == "visual")
        return self.queue.current
    end
    function c:assertHeld(visual)
        self:step()
        assert(native.visualToken(self.actor, "loot_container") == visual and self.queue.current == visual
            and not visual.scCancelled, "Decision cancelled the exact queued loot visual")
        assert(self.bin:contains(self.item) and not self.bag:contains(self.item), "loot moved before completion")
    end
    function c:completePickup(visual)
        self.queue:removeFromQueue(visual)
        visual.scCompleted = true
        assert(native.activityStatus(self.actor) == "result_pending")
        self:step()
        assert(self.bag:contains(self.item) and not self.bin:contains(self.item),
            "Decision did not let Needs claim the completed visual and transfer the exact item")
    end
    function c:take(key)
        return encounter.takePlayerSupply(self.actor, key, function(candidate) return candidate == item end)
    end
    function c:startOtherPickup()
        assert(native.dispatch(actor, "walk", { action = "loot_container", object = shelf,
            container = bin, item = item }, { directNative = true }))
        return queue.current
    end
    return c
end

for _, scenario in ipairs({
    { name = "camp emergency hunger" },
    { name = "camp emergency thirst", drink = true },
    { name = "field emergency hunger", field = true },
    { name = "field emergency thirst", drink = true, field = true },
}) do
    case(scenario.name, function()
        local c = setup(scenario.drink, scenario.field)
        local assessment = needs.assess(c.actor, c.runtime)
        assert(assessment.emergency and (scenario.drink and assessment.thirstEmergency
            or not scenario.drink and assessment.hungerEmergency))
        local visual = c:startPickup()
        c:assertHeld(visual)
        c:completePickup(visual)
        c:step()
        assert(c.consumption and c.consumption.item == c.item
            and c.consumption.action == (scenario.drink and "drink_item" or "eat_food"),
            "Needs did not start consuming the item retrieved by the visual")
    end)
end

-- Both needs share one withdrawal slot. Drive real Decision beats through
-- the queued visual, completed result, exact transfer and consumption request.
for _, row in ipairs({
    { name = "just below emergency thirst", thirst = 0.749 },
    { name = "emergency thirst boundary", thirst = 0.75 },
    { name = "both needs urgent", thirst = 0.90 },
    { name = "thirst rises before completion", thirst = 0.749, rise = true },
    { name = "missing shelf before the meal", thirst = 0.90, missing = true },
    { name = "only water available", thirst = 0.90, water = true },
    { name = "drink before retrieving the meal", thirst = 0.90, water = true, both = true },
}) do
    case(row.name, function()
        local c = setup(row.water, false)
        c.stats.THIRST, c.stats.HUNGER = row.thirst, 0.90
        local info = needs.assess(c.actor, c.runtime)
        assert(info.hungerEmergency and info.thirstEmergency == (row.thirst >= 0.75),
            "unexpected emergency flags")
        local extra, missingReads = nil, 0
        if row.both then
            extra = supplyItem(false)
            c.bin.items[2] = extra
        end
        if row.missing then
            local good = SC.BaseLife.storageRows(nil, true)[1]
            local missing = { x = 0, y = 0, z = 0, category = "fresh_food" }
            c:set("BaseLife.storageRows", { missing, good })
            c:spy("BaseLife.resolveContainer", function(storage)
                if storage == missing then missingReads = missingReads + 1; return nil end
                assert(storage == good)
                return c.bin
            end)
        end
        local function pickup(action, count)
            local visual = c:startPickup()
            assert(encounter.peek(c.actor).supply.item == c.item, "picked the wrong supply")
            c:assertHeld(visual)
            if row.rise then c.stats.THIRST = 0.75 end
            c:completePickup(visual)
            c:step()
            assert(c.consumption and c.consumption.action == action and c.consumption.item == c.item,
                "the exact transferred item did not reach " .. action)
            assert(c.pickups == count and c.transfers == count and not c.queue.current,
                "pickup repeated during overlapping needs")
        end
        pickup(row.water and "drink_item" or "eat_food", 1)
        assert(not row.missing or missingReads > 0, "unavailable shelf was not read")
        if extra then
            assert(c.bin:contains(extra) and #c.bag.items == 1)
            -- The fixture records requests, so apply the drink's effect after verifying it.
            c.stats.THIRST, c.item, c.consumption = 0.20, extra, nil
            pickup("eat_food", 2)
            assert(#c.bag.items == 2 and #c.bin.items == 0)
        end
    end)
end

for _, key in ipairs({ "needs_tin_food", "needs_tin_opener" }) do
    case(key, function()
        local c = setup(false, false)
        local status, reason = c:take(key)
        assert(status == "in_progress" and reason == "camp_supply_looting")
        c:assertHeld(assert(c.queue.current))
    end)
end

local interrupts = {
    { "immediate attacker", function(c) c:contact(true) end },
    { "engagement pressure", function(c) c.snapshot.pressure = 1.5 end },
    { "danger to the player", function(c) c.snapshot.player.danger = 1 end },
    { "retreat order", function(c) c.commands.order, c.commands.commandSerial = "retreat", 2 end },
    { "bleeding", function(c) c.assessment.bleedingCount = 1 end },
    { "downed", function(c) c.assessment.downed = true end },
    { "critical with an urgent dressing change", function(c)
        c.assessment.critical, c.assessment.needsBandageChange = true, true
    end },
    { "faction policy emergency", function(c)
        c.commands.recruited = false
        c:set("FactionBehavior.intentFor", { mode = "hostile" })
    end },
    { "camp fall-back alarm", function(c)
        c:set("BaseAlert.preempts", true)
        c:set("BaseAlert.directiveFor", { mode = "fall_back", score = 120 })
    end },
}

for _, scenario in ipairs(interrupts) do
    case(scenario[1], function()
        local c = setup(false, false)
        local visual = c:startPickup()
        c:assertHeld(visual)
        scenario[2](c)
        c:step()
        assert(visual.scCancelled and c.queue.current ~= visual and c.bin:contains(c.item),
            "fresh emergency did not cancel the exact loot visual on the next decision")
    end)
end

for _, scenario in ipairs(interrupts) do
    case("mixed needs interrupted by " .. scenario[1], function()
        local c = setup(false, false)
        c.stats.THIRST = 0.90
        local visual = c:startPickup()
        c:assertHeld(visual)
        scenario[2](c)
        c:step()
        assert(visual.scCancelled and c.queue.current ~= visual and c.bin:contains(c.item) and not c.transfers,
            "mixed needs ignored " .. scenario[1])
    end)
end

for _, drink in ipairs({ false, true }) do
    for _, kind in ipairs({ "unrelated visual", "build_hammer", "force_crowbar" }) do
        case(kind .. (drink and " during emergency thirst" or " during emergency hunger"), function()
            local c = setup(drink, false)
            if kind == "unrelated visual" then
                c:startOtherPickup()
            else
                local status, reason = c:take(kind)
                assert(status == "in_progress" and reason == "camp_supply_looting")
            end
            local visual = assert(c.queue.current)
            c:step()
            assert(visual.scCancelled and c.queue.current ~= visual, "unrelated loot kept native ownership")
        end)
    end
end

for _, phase in ipairs({ "active", "completed" }) do
    case("fresh meal request during a foreign " .. phase .. " pickup", function()
        local c = setup(false, false)
        local token = c:startOtherPickup()
        if phase == "completed" then
            c.queue:removeFromQueue(token)
            token.scCompleted = true
        end
        local status, reason = c:take("needs_food_2")
        local supply = encounter.peek(c.actor).supply
        assert(status ~= "taken" and not c.transfers and c.bin:contains(c.item) and not c.bag:contains(c.item),
            "fresh request transferred stock with a foreign pickup")
        assert(native.visualToken(c.actor, "loot_container") == token and not token.scCancelled and c.pickups == 1,
            "fresh request disturbed a foreign pickup")
        assert(not (supply and supply.visualToken) and not encounter.hasReservedMeal(c.actor, "needs_food_2"),
            "fresh request adopted a foreign pickup")
        assert(status == "in_progress" and reason == "camp_supply_action_wait", "foreign action did not wait")
    end)
end

local function replacePickup(c)
    local original = c:startPickup()
    assert(native.cancelVisualOwned(c.actor, original, "fixture_replaced"))
    local replacement = c:startOtherPickup()
    assert(replacement ~= original and encounter.peek(c.actor).supply.phase == "visual")
    return replacement
end

case("stale withdrawal cannot protect the replacement visual", function()
    local c = setup(false, false)
    local replacement = replacePickup(c)
    assert(not encounter.hasReservedMeal(c.actor, "needs_food_2"), "wrong token protected a meal")
    c:step()
    assert(replacement.scCancelled, "same-name replacement inherited Needs protection")
end)

case("displaced borrower cannot protect a replacement with an approach token", function()
    local c = setup(false, false)
    local visual = c:startPickup()
    c.queue:removeFromQueue(visual)
    visual.scCompleted = true
    c.atShelf = false
    c:set("Navigation.requestAny", true, "approaching")
    assert(c:take("needs_food_2") == "in_progress")
    local supply = encounter.peek(c.actor).supply
    assert(supply.approachToken and supply.visualToken == visual and supply.phase == "visual"
        and encounter.hasReservedMeal(c.actor, supply.key), "expected a pending visual on the return route")
    native.clearVisual(c.actor)
    local replacement = c:startOtherPickup()
    assert(replacement ~= visual and native.visualToken(c.actor, "loot_container") == replacement)
    assert(not encounter.hasReservedMeal(c.actor, supply.key), "return route hid the replaced pickup")
end)

case("water is not a reserved meal", function()
    local c = setup(true, false)
    c:startPickup()
    assert(encounter.peek(c.actor).supply.key == "needs_water")
    assert(not encounter.hasReservedMeal(c.actor, "needs_water"), "water was treated as a meal")
end)

case("stale withdrawal cannot claim the replacement result", function()
    local c = setup(false, false)
    local replacement = replacePickup(c)
    c.queue:removeFromQueue(replacement)
    replacement.scCompleted = true
    local status, reason = c:take("needs_food_2")
    assert(status == "error" and reason == "camp_supply_animation_replaced"
        and c.bin:contains(c.item) and not c.bag:contains(c.item)
        and native.visualToken(c.actor, "loot_container") == replacement,
        "a replacement completion was claimed or cleared by the old withdrawal")
end)

case("stale withdrawal cannot cancel the replacement visual", function()
    local c = setup(false, false)
    local replacement = replacePickup(c)
    assert(encounter.cancelPlayerSupply(c.actor))
    assert(native.visualToken(c.actor, "loot_container") == replacement and not replacement.scCancelled,
        "releasing the old withdrawal cancelled the replacement visual")
end)

case("emergency hunger keeps the ordinary shelf approach", function()
    local c = setup(false, false)
    local routes, cancelled = 0, 0
    c.atShelf = false
    c:spy("Navigation.requestAny", function(_, _, _, intent)
        assert(intent.action == "move_to_camp_storage" and intent.object == c.shelf)
        routes = routes + 1
        return true, "approaching"
    end)
    c:spy("Navigation.cancel", function(_, reason)
        if reason == "survival_priority" then cancelled = cancelled + 1 end
        return true
    end)
    for _ = 1, 4 do c:step() end
    assert(routes >= 2 and cancelled == 0 and native.activityStatus(c.actor) == "none",
        "ordinary movement should remain a repeatedly serviced Needs decision")
    c.atShelf = true
    c:startPickup()
end)

case("mixed needs retain the accepted approach", function()
    local c = setup(false, false)
    c.atShelf, c.stats.THIRST = false, 0.90
    local first, routes = nil, 0
    c:spy("Navigation.requestAny", function(_, _, _, intent)
        assert(intent.item == c.item and intent.approachToken)
        first, routes = first or intent.approachToken, routes + 1
        assert(first == intent.approachToken, "water discarded the accepted meal route")
        return true, "approaching"
    end)
    for _ = 1, 4 do c:step() end
    assert(routes >= 2 and encounter.hasReservedMeal(c.actor, "needs_food_2"),
        "lost accepted approach while thirsty")
    c.atShelf = true
    c:completePickup(c:startPickup())
end)

local function reserveForOther(c)
    c.atShelf = false
    c:set("Navigation.requestAny", true, "approaching")
    local status = encounter.takePlayerSupply(c.player, "held_meal",
        function(candidate) return candidate == c.item end)
    assert(status == "in_progress" and encounter.peek(c.player).supply.item == c.item,
        "other borrower did not reserve the shelf")
end

case("unreserved food search yields to new emergency water", function()
    local c = setup(false, false)
    reserveForOther(c)
    local function update()
        c.current = c.current + 130
        return needs.update(c.actor, c.player, c.runtime)
    end
    update()
    local handled, reason = update()
    local state = encounter.peek(c.actor)
    assert(handled and reason == "camp_supply_reserved" and not state.supply and state.supplySearches.needs_food_2,
        "expected an unreserved food search")
    local water = supplyItem(true)
    c.bag.items[1], c.stats.THIRST = water, 0.90
    update()
    assert(c.consumption and c.consumption.item == water and c.consumption.action == "drink_item",
        "a waiting food search blocked emergency water")
    assert(not c.transfers and not c.pickups and encounter.peek(c.player).supply.item == c.item)
    encounter.cancelPlayerSupply(c.player)
end)

case("waiting for a busy queue is not an accepted meal", function()
    local c = setup(false, false)
    c:set("GameplayUtil.move", false, "queue_busy")
    for _ = 1, 4 do c:step() end
    local supply = assert(encounter.peek(c.actor).supply)
    assert(supply.key == "needs_food_2" and not supply.approachToken and not supply.visualToken)
    assert(not encounter.hasReservedMeal(c.actor, supply.key), "busy queue protected a meal")
end)

case("expired and reassigned shelf cannot protect a pending meal", function()
    local c = setup(false, false)
    local visual = c:startPickup()
    local supply = encounter.peek(c.actor).supply
    assert(encounter.hasReservedMeal(c.actor, "needs_food_2"), "active meal was not protected")
    assert(not encounter.hasReservedMeal(c.actor, "needs_food_1")
        and not encounter.hasReservedMeal(c.actor, "needs_tin_2.5"), "wrong meal key protected")
    c.current = c.current + SC.Config.get("campStorageReservationMs") + 1
    assert(not encounter.hasReservedMeal(c.actor, supply.key), "expired reservation protected a meal")
    reserveForOther(c)
    assert(encounter.peek(c.actor).supply == supply and native.visualToken(c.actor, "loot_container") == visual)
    assert(not encounter.hasReservedMeal(c.actor, supply.key), "other borrower's lease protected a meal")
    c.stats.THIRST = 0.90
    c.queue:removeFromQueue(visual)
    visual.scCompleted = true
    c:step()
    assert(not c.transfers and c.bin:contains(c.item) and encounter.peek(c.player).supply.item == c.item,
        "lost lease transferred stock or cancelled the sibling withdrawal")
    encounter.cancelPlayerSupply(c.player)
end)

for _, changed in ipairs({ "removed", "replaced" }) do
    case(changed .. " marked shelf before claim", function()
        local c = setup(false, false)
        c.stats.THIRST = 0.90
        local visual = c:startPickup()
        local other = supplyItem(false)
        local replacement = changed == "replaced" and inventory(c.shelf, { other }) or nil
        -- A detached shelf can still report its own item and parent. Only
        -- resolution of the player's storage marker shows the actual change.
        c:set("BaseLife.resolveContainer", replacement)
        c.queue:removeFromQueue(visual)
        visual.scCompleted = true
        c:step()
        assert(not c.transfers and #c.bag.items == 0 and c.bin:contains(c.item)
            and (not replacement or replacement:contains(other)),
            "old visual transferred from a lost or replacement shelf")
    end)
    case(changed .. " stock before claim", function()
        local c = setup(false, false)
        c.stats.THIRST = 0.90
        local visual = c:startPickup()
        local replacement = changed == "replaced" and supplyItem(false) or nil
        c.bin.items[1] = replacement
        assert(not encounter.hasReservedMeal(c.actor, "needs_food_2"), "lost stock protected a meal")
        c.queue:removeFromQueue(visual)
        visual.scCompleted = true
        c:step()
        assert(not c.transfers and #c.bag.items == 0 and c.bin.items[1] == replacement,
            "old visual took missing or replacement stock")
    end)
end

local function windowApproach(c)
    local actor = c.actor
    local window = { square = actor, IsOpen = function(self) return self.open == true end }
    local route = {}
    c.atShelf = false
    function actor:openWindow(object) assert(object == window); self.openingWindow = true end
    function actor:isCompanionTraversalActive() return self.openingWindow == true end
    function actor:cancelCompanionTraversal() self.openingWindow = false; return true end
    c:spy("Navigation.requestAny", function(_, targets, _, intent)
        intent.fromSquare, intent.toSquare = actor, targets[1]
        local _, reason = navTraversal.handleWindow(actor, route, window, actor, targets[1], c.current, intent, {})
        return actor.openingWindow == true, reason
    end)
    for _ = 1, 4 do
        c:step()
        if actor.openingWindow then break end
    end
    local phase, owner, name = native.activityStatus(actor)
    assert(phase == "active" and owner == "traversal" and name == "open_window", "real window action did not start")
    return window
end

do
    local admitWindow, opensFromSide = navTraversal.admitWindow, SC.Topology.windowOpensFromSide
    navTraversal.admitWindow = function() return true end
    SC.Topology.windowOpensFromSide = function() return true end

    case("emergency hunger keeps the exact native shelf traversal", function()
        local c = setup(false, false)
        local window = windowApproach(c)
        c:step()
        assert(c.actor.openingWindow and native.activityStatus(c.actor) == "active", "hunger stopped window opening")
        window.open, c.actor.openingWindow, c.atShelf = true, false, true
        c:startPickup()
    end)

    case("bleeding interrupts the native shelf traversal", function()
        local c = setup(false, false)
        windowApproach(c)
        c:step()
        c.assessment.bleedingCount = 1
        c:step()
        assert(not c.actor.openingWindow, "bleeding did not interrupt window opening")
    end)

    case("stale shelf approach cannot protect a replacement traversal", function()
        local c = setup(false, false)
        local window = windowApproach(c)
        assert(native.interruptOwnedActivity(c.actor, "fixture_replaced"))
        assert(SC.NativeTraversalActions.window(c.actor, "open_window", { object = window }, { directNative = true }))
        c:set("Navigation.requestAny", false, "fixture_no_route")
        c:step()
        assert(not c.actor.openingWindow, "a different window action inherited Needs protection")
    end)

    -- An open window and an empty frame are climbed. The climb waits for the
    -- actor to finish turning before the engine takes it.
    for _, frame in ipairs({ false, true }) do
        case("emergency hunger keeps a climb through " .. (frame and "an empty frame" or "an open window"), function()
            local c = setup(false, false)
            local actor = c.actor
            local window = { square = actor, IsOpen = function() return true end }
            local allowed = { canClimbThrough = function() return true end, objectOpen = function() return true end }
            local route = {}
            c.atShelf = false
            function actor:getCompanionActionStateName() return "turning" end
            c:spy("Navigation.requestAny", function(_, targets, _, intent)
                local handled, reason
                if frame then
                    handled, reason = navTraversal.handleWindowFrame(actor, window, actor, targets[1], c.current, intent, allowed)
                else
                    handled, reason = navTraversal.handleWindow(actor, route, window, actor, targets[1], c.current, intent, allowed)
                end
                return handled ~= false, reason
            end)
            for _ = 1, 4 do
                c:step()
                if native.activityStatus(actor) ~= "none" then break end
            end
            local _, owner, name, _, record = native.activityStatus(actor)
            assert(owner == "traversal" and name == "climb_window", "the climb was not requested")
            c:step()
            local _, _, _, _, after = native.activityStatus(actor)
            assert(after == record, "hunger dropped the waiting climb")
        end)
    end

    navTraversal.admitWindow, SC.Topology.windowOpensFromSide = admitWindow, opensFromSide
end

case("a withdrawal leaves the next companion's quiet pause alone", function()
    local first = setup(false, false)
    first:assertHeld(first:startPickup())
    local second = setup(false, false)
    second.stats = { HUNGER = 0.2, THIRST = 0.2, FATIGUE = 0.2 }
    local reads = 0
    SC.NativeActions = setmetatable({ activityStatus = function(...)
        reads = reads + 1
        return native.activityStatus(...)
    end }, { __index = native })
    local visual = second:startOtherPickup()
    second:step()
    assert(reads > 0 and second.queue.current == visual, "the calm camp pick-up was not held")
    local before = reads
    second:step()
    assert(reads == before, "a calm camp pick-up was read again during its quiet pause")
end)

do
    local ladderSafety = nativeTraversal.ladderSafety
    nativeTraversal.ladderSafety = function() return true end

    -- A climb waits for the actor to finish turning before the engine takes it.
    case("emergency hunger keeps a ladder climb that waits to start", function()
        local c = setup(false, false)
        local actor = c.actor
        local link = { bottom = c.shelf.square, top = { x = 1, y = 0, z = 1 }, upObject = {} }
        c.atShelf = false
        function actor:isCompanionVerticalClimbProtected() return false end
        function actor:getCompanionActionStateName() return "turning" end
        c:spy("Navigation.requestAny", function(_, _, _, intent)
            intent.ladderLink = link
            return nativeTraversal.ladder(actor, "climb_ladder", intent, { directNative = true })
        end)
        for _ = 1, 4 do
            c:step()
            if native.activityStatus(actor) ~= "none" then break end
        end
        local _, owner, name, _, record = native.activityStatus(actor)
        assert(owner == "traversal" and name == "climb_ladder", "the ladder climb was not requested")
        c:step()
        local _, _, _, _, after = native.activityStatus(actor)
        assert(after == record, "hunger dropped the waiting climb")
        c.assessment.bleedingCount = 1
        c:step()
        _, _, _, _, after = native.activityStatus(actor)
        assert(after ~= record, "bleeding did not drop the waiting climb")
    end)

    nativeTraversal.ladderSafety = ladderSafety
end

-- Keep the actual decision, bounded food search, dispatcher and exact queue
-- cancellation. Only the native Eat callbacks and the seated post are faked.
do
    local original = ISEatFoodAction
    local function patient()
        local c = setup(false, false)
        c.commands.order = "stay"
        c.entry = { actor = c.actor, recruited = true, rescueLeg = "left" }
        function c.actor:isSitOnGround() return true end
        function c.actor:setVariable(key) if key == "forceGetUp" then c.getUp = true end end
        c:set("Registry.byId", c.entry)
        c:set("Rescue.blocksMovement", true)
        c:set("Rescue.mobility", "down")
        c:set("Rescue.fullRecruit", true)
        c:set("Commands.patientAtRest", true)
        c.bin.items, c.bag.items = {}, { c.item }
        c.item.left, c.item.container = -0.15, c.bag
        function c.item:getHungChange() return self.left end
        function c.item:getContainer() return self.container end
        function c.item:getRequireInHandOrInventory() return nil end
        c.receipts, c.moves, c.bites = {}, 0, 0
        c:spy("PatientCare.meal", function(actor, name, relief, interrupted)
            c.receipts[#c.receipts + 1] = { actor, name, relief, interrupted }
        end)
        c:spy("GameplayUtil.move", function(actor, mode, intent)
            c.moves = c.moves + 1
            assert(intent.action == "eat_food" and intent.item == c.item)
            return native.dispatch(actor, mode, intent, { directNative = true })
        end)
        local function bite(self, partial)
            c.bites = c.bites + 1
            if c.noBite then return true end
            if not c.noRelief then c.stats.HUNGER = c.stats.HUNGER - (partial and 0.05 or 0.15) end
            if c.noLoss then return true end
            if partial then self.item.left = -0.10
            else c.bag.items, self.item.container = {}, c.transfer end
            return true
        end
        ISEatFoodAction = { new = function(_, actor, item, percentage)
            assert(actor == c.actor and item == c.item and percentage == 1)
            local action = ISBaseTimedAction:new(actor)
            action.item = item
            function action:isValid() return c.bag:contains(self.item) end
            function action:getJobDelta() return c.progress or 0.25 end
            function action:complete() return bite(self, false) end
            function action:serverStop() return bite(self, true) end
            return action
        end }
        function c:beginMeal()
            self:step()
            local active, kind = native.needsStatus(self.actor)
            assert(active and kind == "eat" and self.queue.current.item == self.item, "no seated stock meal")
            assert(not self.getUp and self.commands.order == "stay" and self.state.currentKey == "resting_patient"
                and not self.transfers and self.moves == 1 and self.bites == 0 and #self.receipts == 0,
                "handoff or start counted as consumption")
            return self.queue.current
        end
        return c
    end

    case("patient full bite", function()
        local c = patient()
        local action = c:beginMeal()
        c:step()
        assert(c.moves == 1 and c.queue.current == action, "duplicate seated meal")
        assert(action:complete())
        local row = c.receipts[1]
        assert(row and row[1] == c.actor and row[2] == "Base.Crisps"
            and math.abs(row[3] - 0.15) < 0.0001 and row[4] == false, "missing full meal receipt")
        action:complete()
        action:stop()
        assert(c.bites == 1 and #c.receipts == 1, "repeated full meal")
    end)
    case("patient partial bite", function()
        local c = patient()
        local action = c:beginMeal()
        local later = {}
        c.queue.queue[2] = later
        assert(native.cancelNeeds(c.actor, "test"))
        assert(c.queue.queue[2] == later and action.forcedStop, "other queued action lost")
        local row = c.receipts[1]
        assert(row and row[4] == true and math.abs(row[3] - 0.05) < 0.0001
            and c.bag:contains(c.item), "missing partial meal receipt")
        action:stop()
        action:complete()
        assert(c.bites == 1 and #c.receipts == 1, "repeated partial bite")
    end)
    for _, fault in ipairs({ "noRelief", "noLoss", "transfer", "noBite" }) do
        case("patient unconfirmed " .. fault, function()
            local c = patient()
            local action = c:beginMeal()
            c[fault] = c.bin
            if fault == "noBite" then action:stop() else action:complete() end
            assert(#c.receipts == 0 and c.bites == 1, "unverified consumption counted")
        end)
    end
    for _, fault in ipairs({ "notCarried", "unsafe", "spice", "tool", "notHungry",
        "trial", "notResting", "wrongOrder", "threat", "pressure", "bleeding", "otherAction" }) do
        case("patient refusal " .. fault, function()
            local c = patient()
            local foreign = {}
            if fault == "notCarried" then c.bag.items, c.bin.items, c.item.container = {}, { c.item }, c.bin
            elseif fault == "unsafe" then function c.item:isRotten() return true end
            elseif fault == "spice" then function c.item:isSpice() return true end
            elseif fault == "tool" then function c.item:getRequireInHandOrInventory() return {} end
            elseif fault == "notHungry" then c.stats.HUNGER = 0.30
            elseif fault == "trial" then c:set("Rescue.fullRecruit", false)
            elseif fault == "notResting" then c:set("Commands.patientAtRest", false)
            elseif fault == "wrongOrder" then c.commands.order = "follow"
            elseif fault == "threat" then c.snapshot.immediateCount = 1
            elseif fault == "pressure" then c.snapshot.pressure = 1.5
            elseif fault == "bleeding" then c.assessment.bleedingCount = 1
            elseif fault == "otherAction" then c.queue.current, c.queue.queue[1] = foreign, foreign end
            c:step()
            assert(not c.pickups and not c.transfers and #c.receipts == 0
                and (fault == "otherAction" and c.queue.current == foreign or c.moves == 0),
                "unsafe or unavailable food dispatched")
        end)
    end
    for _, fault in ipairs({ "order", "post", "poison", "token" }) do
        case("patient changed " .. fault, function()
            local c = patient()
            local action = c:beginMeal()
            if fault == "order" then c.commands.commandSerial = 2
            elseif fault == "post" then c:set("Commands.patientAtRest", false)
            elseif fault == "poison" then function c.item:getPoisonPower() return 40 end
            elseif fault == "token" then action.item = supplyItem(false) end
            action:complete()
            action:stop()
            assert(c.bites == 0 and #c.receipts == 0, "changed meal still consumed")
        end)
    end
    case("patient medical panel before first bite", function()
        local c = patient()
        local action = c:beginMeal()
        c.progress = 0
        c:set("MedicalUI.current", { actor = c.actor })
        c:step()
        assert(action.forcedStop and not c.queue.current and c.bites == 0 and #c.receipts == 0,
            "medical panel did not cancel an unstarted meal cleanly")
    end)
    case("patient replacement activity", function()
        local c = patient()
        local action = c:beginMeal()
        c.queue:removeFromQueue(action)
        assert(native.finishNeeds(c.actor))
        local other = ISBaseTimedAction:new(c.actor)
        ISTimedActionQueue.add(other)
        assert(native._trackNeedsForTests(c.actor, { kind = "eat", timedAction = other }))
        c.assessment.bleedingCount = 1
        c:step()
        action:complete()
        action:stop()
        assert(c.queue.current == other and not other.forcedStop and not action.forcedStop
            and c.bites == 0, "old meal interrupted a replacement")
    end)
    case("patient under player care", function()
        local c = patient()
        c:set("Medical.treatmentHolder", c.player)
        c:step()
        assert(not c.pickups and c.moves == 0 and #c.receipts == 0, "started eating under treatment")
        c:set("Medical.treatmentHolder", nil)
        c.current = c.current + 2100
        c:beginMeal()
    end)
    case("patient claimed between meal decisions", function()
        local c = patient()
        local action = c:beginMeal()
        local helper = {}
        c:set("Medical.treatmentHolder", helper)
        assert(not action:isValid() and not action:complete(), "meal committed during care")
        c:step()
        assert(action.forcedStop and not c.queue.current and c.bites == 0 and #c.receipts == 0
            and SC.Medical.treatmentHolder(c.actor) == helper, "meal failed to yield to doctor")
    end)
    case("panel closed while first aid remains queued", function()
        local c = patient()
        local target = c.actor
        c:spy("Medical.playerSelfCareActive", function(actor) return target == actor end)
        c:step()
        assert(c.moves == 0 and c.bites == 0, "ate while first aid was queued")
        target = c.player
        c.current = c.current + 2100
        local action = c:beginMeal()
        target = c.actor
        assert(not action:isValid() and not action:complete(), "ate after player targeted patient")
        c:step()
        assert(action.forcedStop and not c.queue.current and c.bites == 0 and #c.receipts == 0,
            "partial meal during player first aid")
    end)
    case("patient interruption and retry", function()
        local c = patient()
        local action = c:beginMeal()
        c.noBite, c.snapshot.immediateCount = true, 1
        c:step()
        assert(action.forcedStop and not c.queue.current and #c.receipts == 0, "threat did not interrupt")
        c.noBite, c.snapshot.immediateCount = false, 0
        c:step()
        assert(not c.queue.current, "same tick meal retry")
        c.current = c.current + 2100
        c:step()
        assert(c.queue.current and c.queue.current ~= action, "interrupted meal was not retried")
    end)
    local originalDrink = ISDrinkFromBottle
    local function thirsty()
        local c = patient()
        local water = supplyItem(true)
        function water:getContainer() return c.bag end
        c.item, c.bag.items, c.stats.THIRST, c.sips = water, { water }, 0.9, 0
        c:spy("GameplayUtil.move", function(actor, mode, intent)
            c.moves = c.moves + 1
            assert(intent.action == "drink_item" and intent.item == water)
            return native.dispatch(actor, mode, intent, { directNative = true })
        end)
        ISDrinkFromBottle = { new = function(_, actor, item, uses)
            assert(actor == c.actor and item == water and uses >= 1)
            local action = ISBaseTimedAction:new(actor)
            action.item, action.uses = item, uses
            function action:isValid() return c.bag:contains(self.item) end
            function action:getJobDelta() return c.progress or 0.5 end
            function action:drink(_, share) c.sips = c.sips + share end
            function action:complete() self:drink(self.item, 1) return true end
            return action
        end }
        return c, water
    end
    case("patient drinks carried water where they sit", function()
        local c, water = thirsty()
        c:step()
        local active, kind = native.needsStatus(c.actor)
        assert(active and kind == "drink" and c.queue.current.item == water, "no seated drink")
        assert(not c.getUp and c.commands.order == "stay" and c.state.currentKey == "resting_patient"
            and not c.transfers and c.moves == 1 and c.sips == 0, "the drink moved the patient")
        local action = c.queue.current
        c:step()
        assert(c.moves == 1 and c.queue.current == action, "duplicate seated drink")
        action:complete()
        action:stop()
        assert(c.sips == 1 and #c.receipts == 0, "a drink was repeated or logged as a meal")
    end)
    case("danger stops a seated drink after the share swallowed", function()
        local c = thirsty()
        c:step()
        local action = c.queue.current
        c.snapshot.immediateCount = 1
        c:step()
        assert(action.forcedStop and not c.queue.current and c.sips == 0.5, "the drink was not stopped once")
    end)
    for _, fault in ipairs({ "none", "tainted", "shelf", "trial", "notResting", "treated" }) do
        case("patient waits for a drink " .. fault, function()
            local c, water = thirsty()
            if fault == "none" then c.bag.items = {}
            elseif fault == "tainted" then
                local fluid = water:getFluidContainer()
                function fluid:isTainted() return true end
                function fluid:contains(kind) return kind == Fluid.TaintedWater end
                function water:getFluidContainer() return fluid end
            elseif fault == "shelf" then c.bag.items, c.bin.items = {}, { water }
            elseif fault == "trial" then c:set("Rescue.fullRecruit", false)
            elseif fault == "notResting" then c:set("Commands.patientAtRest", false)
            else c:set("Medical.treatmentHolder", c.player) end
            c:step()
            assert(c.moves == 0 and not c.queue.current and not c.pickups and not c.getUp, "the patient went for water")
        end)
    end
    ISDrinkFromBottle = originalDrink
    case("patient without water still eats", function()
        local c = patient()
        c.stats.THIRST = 0.9
        c:beginMeal()
    end)
    case("resting patient reaches seated first aid only", function()
        local c = patient()
        local calls, whole = 0, 0
        c:spy("Medical.restingCare", function(actor, runtime, assessment)
            assert(actor == c.actor, "wrong actor")
            assert(type(runtime) == "table" and runtime.decision == c.state, "wrong runtime")
            assert(assessment.bleedingCount == 1, "wrong assessment")
            calls = calls + 1
            return true
        end)
        c:spy("Medical.update", function() whole = whole + 1 return true end)
        c.assessment.bleedingCount = 1
        c:step()
        assert(calls == 1 and whole == 0 and c.state.currentKey == "resting_patient", "seated care was not asked")
    end)
    ISEatFoodAction = original
end

assert(SC_TEST_DECISION_LOOP_RESTORE)()
assert(#failures == 0, table.concat(failures, "\n"))
SC_TEST_REPORT = "DECISION_NEEDS_WITHDRAWAL cases=" .. cases
