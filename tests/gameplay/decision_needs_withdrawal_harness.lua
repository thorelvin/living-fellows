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
        add = function(action) queue.current, queue.queue[1] = action, action end,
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
    c:step()
    assert(replacement.scCancelled, "same-name replacement inherited Needs protection")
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

assert(SC_TEST_DECISION_LOOP_RESTORE)()
assert(#failures == 0, table.concat(failures, "\n"))
SC_TEST_REPORT = "DECISION_NEEDS_WITHDRAWAL cases=" .. cases
