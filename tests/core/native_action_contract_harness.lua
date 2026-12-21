-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local SC = LivingFellows
-- review 3.4: the native target-coord contract. An explicit targetKind is
-- authoritative; otherwise the caller's inference decides, so a tile centers on
-- +0.5 while an exact world position is never shifted.
local centerTargetOnTile = SC.NativeActions._centerTargetOnTileForTests
check(type(centerTargetOnTile) == "function", "target-centring contract seam is exposed")
check(centerTargetOnTile({ targetKind = "square" }, false) == true,
    "an explicit square target kind forces tile centring regardless of inference")
check(centerTargetOnTile({ targetKind = "world" }, true) == false,
    "an explicit world target kind suppresses tile centring regardless of inference")
check(centerTargetOnTile({}, true) == true and centerTargetOnTile({}, false) == false,
    "with no explicit kind the caller's inference is used unchanged")
check(centerTargetOnTile(nil, true) == true,
    "a missing intent falls back to the caller's inference")
local centreActor = { x = 10.5, y = 20.5, z = 0 }
local tileCorner = { x = 10, y = 20, z = 0 }
local atSquare = SC.GameplayUtil.arrived(centreActor, tileCorner, {
    targetKind = "square", distance = 0.1,
})
local atWorld = SC.GameplayUtil.arrived(centreActor, tileCorner, {
    targetKind = "world", distance = 0.1,
})
check(atSquare == true and atWorld == false,
    "shared arrival centres square targets without shifting exact world coordinates")

;(function()
    -- Review F02: cancelling a tracked needs action cleared the actor's whole
    -- timed-action queue, which also removes whatever a vanilla or third-party
    -- action had queued behind ours -- and restoring our own borrowed item does
    -- not give them their place back. Cancel exactly what this record owns, as
    -- cancelWork already does.
    local NA = SC.NativeActions
    check(type(NA) == "table" and type(NA.cancelNeeds) == "function",
        "native actions exposes needs cancellation")
    local needsActor = { __class = "IsoPlayer" }
    function needsActor:getModData() self.data = self.data or {} return self.data end
    local ourAction = { character = needsActor, action = "drink" }
    local theirAction = { character = needsActor, action = "someone_elses" }
    local queue = { current = ourAction, list = { ourAction, theirAction } }
    function queue:removeFromQueue(timedAction)
        for index, value in ipairs(self.list) do
            if value == timedAction then table.remove(self.list, index) return end
        end
    end
    local previousQueueApi = ISTimedActionQueue
    local cleared = 0
    ISTimedActionQueue = {
        getTimedActionQueue = function() return queue end,
        clear = function() cleared = cleared + 1 queue.list = {} queue.current = nil end,
    }
    NA.resetNeeds(needsActor)
    check(NA._trackNeedsForTests(needsActor, { timedAction = ourAction, kind = "drink" }),
        "a needs record can be installed for cancellation")
    local ok = NA.cancelNeeds(needsActor, "danger")
    ISTimedActionQueue = previousQueueApi
    check(ok == true, "cancelling a tracked needs action succeeds")
    check(cleared == 0, "cancelling a needs action never clears the whole queue")
    check(#queue.list == 1 and queue.list[1] == theirAction,
        "an unrelated queued action survives a needs cancellation: " .. tostring(#queue.list))
end)()

;(function()
    local actions = SC.NativeActions
    local square = { getX = function() return 20 end, getY = function() return 40 end,
        getZ = function() return 0 end }
    local inventory = { items = {} }
    function inventory:contains(item) return self.items[item] == true end
    local function item(kind)
        local value = { getFullType = function() return kind end,
            getContainer = function() return inventory end }
        inventory.items[value] = true
        return value
    end
    local held, bait, cage, corpse = item("Base.Axe"), item("Base.Carrots"),
        item("Base.TrapCage"), item("Base.CorpseAnimal")
    local rabbit, knife = item("Base.Animal"), item("Base.HuntingKnife")
    function rabbit:getAnimal() return self end
    function knife:getCondition() return 5 end
    function knife:hasTag(tag) return tag == "BUTCHER_ANIMAL" end
    local body = { getStaticMovingObjectIndex = function() return 0 end }
    local actor = { primary = held }
    function actor:getInventory() return inventory end
    function actor:getPrimaryHandItem() return self.primary end
    function actor:getSecondaryHandItem() return self.secondary end
    function actor:setPrimaryHandItem(value) self.primary = value end
    function actor:setSecondaryHandItem(value) self.secondary = value end
    function actor:getCurrentSquare() return square end
    function actor:getPerkLevel() return 0 end
    function actor:isTimedActionInstant() return false end
    function actor:getModData() self.data = self.data or {} return self.data end
    local queue = { queue = {} }
    function queue:removeFromQueue(entry)
        for index, candidate in ipairs(self.queue) do
            if candidate == entry then table.remove(self.queue, index) return end
        end
    end
    ISTimedActionQueue = {
        getTimedActionQueue = function() return queue end,
        add = function(entry) queue.current, queue.queue[1] = entry, entry end,
    }
    local function finishAction()
        queue:removeFromQueue(queue.current)
        queue.current = nil
    end
    local effects, observations = 0, 0
    local current, observed = true, true
    local function action(fields)
        fields.character, fields.action = actor, {}
        fields.isValid = function() return true end
        fields.forceStop = function(self) self.stopped = true end
        return fields
    end
    ISAddBaitAction = { new = function(_, _, food, target)
        return action({ bait = food, trap = target,
            complete = function() effects = effects + 1 return true end })
    end }
    ISCheckTrapAction = { new = function(_, _, target)
        return action({ trap = target, complete = function()
            check(actor.primary == nil, "stock collection sees no unrelated heavy gear")
            effects = effects + 1
            actor.primary = corpse
            return true
        end })
    end }
    TrapBO = { new = function(_, _, trapItem)
        return { trap = trapItem, isValid = function(_, target) return target == square end,
            getSprite = function() return "trap sprite" end }
    end }
    ISBuildAction = { new = function(_, _, builder, x, y, z, north, sprite, time)
        check(builder.player == -1 and x == 20 and y == 40 and z == 0 and not north
            and sprite == "trap sprite", "build keeps real position and no player cursor")
        return action({ item = builder, square = square, maxTime = time, perform = function(self)
            effects = effects + 1
            self.item.javaObject = {}
            finishAction()
        end })
    end }
    ISDropAnimalCorpseAndThen = { new = function(_, _, exact, continuation)
        check(continuation == nil, "stock corpse placement does not queue player movement")
        return action({ item = exact, complete = function() effects = effects + 1 return true end })
    end }
    ISKillAnimalInInventory = { new = function(_, _, exact)
        return action({ animalItem = exact, complete = function() effects = effects + 1 return true end })
    end }
    ISButcherAnimal = { new = function(_, _, target)
        return action({ body = target, complete = function(self)
            check(self.body == body and self.animal == body and actor.primary == knife,
                "stock butchering has the exact body and equipped native knife")
            effects = effects + 1
            return true
        end })
    end }
    local trap = {}
    local function start(operation, supplied)
        return SC_TEST_NATIVE_STARTERS.startTrapping(actor, { operation = operation, jobId = "job:trap", item = supplied,
            square = square, trap = trap, body = body, knife = knife, validate = function() return current end,
            observe = function(timedAction)
                observations = observations + 1
                if operation == "place" then check(timedAction.item.javaObject ~= nil, "observe sees the native trap") end
                return observed, "fixture_observation_failed"
            end })
    end
    check(start("bait", bait), "queue stock bait action")
    check(actions.workActionStatus(actor, "job:trap") == "active"
        and actions.workActionStatus(actor, "job:other") == "different", "status retains exact job ownership")
    current = false
    check(queue.current:complete() == false and effects == 0 and observations == 0,
        "a lost intent blocks the final effect")
    finishAction()
    check(actions.workActionStatus(actor, "job:trap") == "failed" and actions.finishWork(actor),
        "a stale action settles as failed")
    current = true

    check(start("collect"), "queue stock catch action")
    check(queue.current:complete() == true and queue.current:complete() == true
        and effects == 1 and observations == 1, "native effect and observed receipt run exactly once")
    finishAction()
    check(actions.workActionStatus(actor, "job:trap") == "completed" and actions.finishWork(actor)
        and actor.primary == held, "observed catch completion restores exact hands")

    check(start("place", cage), "queue stock build action")
    check(queue.current:perform() == true and effects == 2 and observations == 2
        and actions.workActionStatus(actor, "job:trap") == "completed" and actions.finishWork(actor),
        "nil stock build return requires a verified world object")

    observed = false
    check(start("bait", bait) and queue.current:complete() == false,
        "a stock success without confirmed effects is not completed")
    check(queue.current:complete() == false and effects == 3 and observations == 3, "uncertain effect is never replayed")
    finishAction()
    local status, reason = actions.workActionStatus(actor, "job:trap")
    check(status == "failed" and reason == "fixture_observation_failed" and actions.finishWork(actor),
        "unverified completion reports the observer's reason")

    check(start("drop", corpse), "queue stock corpse placement")
    local deferred, foreign = queue.current, {}
    queue.queue[2] = foreign
    check(actions.cancelWork(actor, "danger") and queue.queue[1] == foreign,
        "cancel removes only the owned timed action")
    check(deferred:complete() == false and effects == 3 and actions.workActionStatus(actor) == "none",
        "cancelled action cannot apply a delayed effect")

    queue.queue, observed = {}, true
    local emptyAnimal = item("Base.Animal")
    function emptyAnimal:getAnimal() error("native animal state unavailable") end
    local accepted, rejected = start("kill", emptyAnimal)
    check(not accepted and rejected == "trapping_native_target_invalid",
        "a failed native animal lookup cannot authorize an inventory kill")
    check(start("kill", rabbit), "queue stock inventory rabbit action")
    function rabbit:getAnimal() error("animal removed from its wrapper") end
    check(queue.current:complete() == false and effects == 3,
        "a lost embedded animal blocks the final effect")
    finishAction()
    check(actions.finishWork(actor), "empty native animal action can settle")
    function rabbit:getAnimal() return self end
    check(start("kill", rabbit), "queue stock inventory rabbit action")
    queue.current.animalItem = corpse
    check(queue.current:complete() == false and effects == 3, "a substituted item cannot be killed")
    finishAction()
    check(actions.finishWork(actor), "changed exact-item action can settle")
    check(start("butcher") and queue.current:complete() and effects == 4,
        "exact ground butchering completes once")
    finishAction()
    check(actions.workActionStatus(actor, "job:trap") == "completed" and actions.finishWork(actor)
        and actor.primary == held, "butchering returns previous held equipment")
end)()

-- The companion's own forage pick: the stock pose and sound, the effect once
-- and only on completion with the exact intent, and exact cancellation.
;(function()
    local actions = SC.NativeActions
    local square = { getX = function() return 44 end, getY = function() return 12 end,
        getZ = function() return 0 end }
    local inventory = { items = {} }
    function inventory:contains(item) return self.items[item] == true end
    local held = { getFullType = function() return "Base.Axe" end, getContainer = function() return inventory end }
    inventory.items[held] = true
    local actor = { primary = held, faced = {}, sounds = {} }
    function actor:getInventory() return inventory end
    function actor:getPrimaryHandItem() return self.primary end
    function actor:getSecondaryHandItem() return self.secondary end
    function actor:setPrimaryHandItem(value) self.primary = value end
    function actor:setSecondaryHandItem(value) self.secondary = value end
    function actor:isTimedActionInstant() return false end
    function actor:faceLocation(x, y) self.faced[#self.faced + 1] = { x, y } end
    function actor:shouldBeTurning() return false end
    function actor:playSound(name) self.sounds[#self.sounds + 1] = name return 1 end
    local queue = { queue = {} }
    function queue:removeFromQueue(entry)
        for index, candidate in ipairs(self.queue) do
            if candidate == entry then table.remove(self.queue, index) return end
        end
    end
    local previousQueue = ISTimedActionQueue
    ISTimedActionQueue = {
        getTimedActionQueue = function() return queue end,
        add = function(entry) queue.current, queue.queue[1] = entry, entry end,
    }
    local current, effects, result, detail = true, 0, true, nil
    local function start()
        return SC_TEST_NATIVE_STARTERS.startForaging(actor, { jobId = "job:forage", square = square,
            validate = function() return current end,
            effect = function() effects = effects + 1 return result, detail end })
    end
    check(not SC_TEST_NATIVE_STARTERS.startForaging(actor, { jobId = "job:forage", square = square,
        validate = function() return true end }), "a pick without an effect is refused")
    current = false
    local accepted, why = start()
    check(not accepted and why == "foraging_intent_changed" and effects == 0, "a stale intent never queues")
    current = true
    check(start(), "queue the companion forage action")
    local timed = queue.current
    check(timed.maxTime == 50 and timed.stopOnWalk == true, "the stock 50-tick pick stops if the forager walks off")
    check(actions.workActionStatus(actor, "job:forage") == "active"
        and actions.workActionStatus(actor, "job:other") == "different", "status keeps exact job ownership")
    check(timed:waitToStart() == false and actor.faced[1][1] == 44 and actor.faced[1][2] == 12,
        "the forager turns to the spot")
    timed:start()
    check(actor.lastAnimation == "Forage" and actor.sounds[1] == "ForagingPickup",
        "the stock Forage animation and pickup sound play")
    timed:perform()
    timed:perform()
    check(effects == 1 and actions.workActionStatus(actor, "job:forage") == "completed",
        "the pick runs exactly once, on completion")
    check(actions.finishWork(actor) and actor.primary == held, "completion restores the held item")

    check(start(), "queue a second pick")
    timed = queue.current
    current = false
    timed:perform()
    check(effects == 1 and actions.workActionStatus(actor, "job:forage") == "failed"
        and actions.finishWork(actor), "a lost intent takes nothing and settles as failed")
    current = true

    check(start(), "queue a pick that will be interrupted")
    timed = queue.current
    timed:stop()
    timed:perform()
    check(effects == 1 and actions.workActionStatus(actor, "job:forage") == "failed"
        and actions.finishWork(actor), "an interrupted pick cannot apply later")

    result, detail = false, "forage_spot_gone"
    check(start(), "queue a pick whose spot vanishes")
    queue.current:perform()
    local status, reason = actions.workActionStatus(actor, "job:forage")
    check(effects == 2 and status == "failed" and reason == "forage_spot_gone" and actions.finishWork(actor),
        "an effect that takes nothing reports its reason")

    result, detail = true, nil
    check(start(), "queue a pick to cancel")
    local cancelled = queue.current
    check(actions.cancelWork(actor, "danger") and queue.current == nil, "danger cancels the exact pick")
    cancelled:perform()
    check(effects == 2 and actions.workActionStatus(actor, "job:forage") == "none",
        "a cancelled pick cannot apply a delayed effect")
    ISTimedActionQueue = previousQueue
end)()

;(function()
    local actions = SC.NativeActions
    local listMethods = {
        add = function(self, value) self[#self + 1] = value end,
        contains = function(self, value)
            for _, candidate in ipairs(self) do if candidate == value then return true end end
            return false
        end,
    }
    ArrayList = { new = function() return setmetatable({}, { __index = listMethods }) end }
    local snare, fishing = "MakeSnareTrap", "MakeFishingRod"
    local skill = { getPerk = function() return "Woodwork" end, getLevel = function() return 1 end }
    local sawInput, woodInput, twineInput = {}, {}, {}
    local inputs = { sawInput, woodInput, twineInput }
    local ioIndices = { [sawInput] = 0, [woodInput] = 1, [twineInput] = 2 }
    local scriptItem = { getFullName = function() return "Base.TrapSnare" end }
    local output = { getPossibleResultItems = function() return { scriptItem } end,
        getIntAmount = function() return 1 end }
    local recipe = { getName = function() return snare end,
        getInputs = function() return inputs end,
        getOutputs = function() return { output } end,
        getRequiredSkillCount = function() return 1 end,
        getRequiredSkill = function() return skill end,
        getIndexForIO = function(_, input) return ioIndices[input] end,
        getIOForIndex = function(_, index) return inputs[index + 1] end,
        checkAutoLearnAnySkills = function(_, actor)
            if actor.level >= 1 then actor.known[snare] = true end
        end }
    local recipes = { [snare] = recipe, [fishing] = { getName = function() return fishing end } }
    for _, name in ipairs({ "MakeStickTrap", "MakeWoodenBoxTrap", "MakeCageTrap", "MakeTrapBox" }) do
        recipes[name] = { getName = function() return name end, checkAutoLearnAnySkills = function() end }
    end
    getScriptManager = function()
        return { getCraftRecipe = function(_, name) return recipes[name] end }
    end
    local inventory = { items = {} }
    function inventory:contains(item) return self.items[item] == true end
    local function item(fullType)
        local value = { getFullType = function() return fullType end,
            getContainer = function() return inventory end }
        inventory.items[value] = true
        return value
    end
    local saw, wood, twine = item("Base.Saw"), item("Base.Plank"), item("Base.Twine")
    local actor = { known = {}, level = 0 }
    function actor:getInventory() return inventory end
    function actor:getPerkLevel(name) return name == "Woodwork" and self.level or 0 end
    function actor:isRecipeActuallyKnown(value) return self.known[value:getName()] == true end
    function actor:getKnownRecipes()
        return { contains = function(_, name) return self.known[name] == true end }
    end
    function actor:tooDarkToRead() return false end
    function actor:getModData() self.data = self.data or {} return self.data end
    local queue = { queue = {} }
    ISTimedActionQueue = {
        getTimedActionQueue = function() return queue end,
        add = function(entry) queue.current, queue.queue[1] = entry, entry end,
    }
    local function settle(job)
        queue.current, queue.queue = nil, {}
        check(actions.workActionStatus(actor, job) == "completed" and actions.finishWork(actor),
            "the exact stock work completion settles")
    end
    HandcraftLogic = { new = function()
        local logic = { selected = {} }
        function logic:setContainers(values) self.containers = values end
        function logic:setRecipe(value) self.recipe = value end
        function logic:setTargetVariableInputRatio(value) self.ratio = value end
        function logic:setManualSelectInputs(value) self.manual = value end
        function logic:clearManualInputs() self.selected = {} end
        function logic:setManualInputsFor(input, values) self.selected[input] = values return true end
        function logic:canPerformCurrentRecipe()
            return self.containers[1] == inventory and self.recipe == recipe and self.ratio == 1
                and self.manual and self.selected[sawInput][1] == saw
                and self.selected[woodInput][1] == wood and self.selected[twineInput][1] == twine
        end
        return logic
    end }
    local effects, observations = 0, 0
    ISHandcraftAction = { new = function(_, reader, selectedRecipe, containers, _, _, manual)
        local native = { character = reader, craftRecipe = selectedRecipe, manualInputs = manual }
        function native:performRecipe()
            effects = effects + 1
            inventory.items[wood] = nil
            local craft = item("Base.TrapSnare")
            self.logic = { getCreatedOutputItems = function(_, result) result:add(craft) end }
        end
        return native
    end }
    local intent = {
        jobId = "trap:supply", recipe = snare, output = "Base.TrapSnare",
        inputs = { { saw }, { wood }, { twine } },
        validate = function() return true end,
        observe = function(crafted)
            observations = observations + 1
            return crafted:getFullType() == "Base.TrapSnare" and inventory:contains(crafted)
        end,
    }
    local ready, reason = SC_TEST_NATIVE_STARTERS.startTrapCraft(actor, intent)
    check(not ready and reason == "trap_recipe_unknown", "native knowledge gates a recipe")
    actor.known[snare] = true
    ready, reason = SC_TEST_NATIVE_STARTERS.startTrapCraft(actor, intent)
    check(not ready and reason == "trap_recipe_skill_required", "knowing it cannot waive the native skill")
    actor.known[snare], actor.level = false, 1
    check(SC.TrapCraftWork.refreshTrapRecipeUnlocks(actor) and actor.known[snare], "the native level hook unlocks the trap")
    check(SC_TEST_NATIVE_STARTERS.startTrapCraft(actor, intent) and queue.current:performRecipe()
        and queue.current:performRecipe() and effects == 1 and observations == 1,
        "only native handcraft performs the exact-input recipe and emits one observed result")
    check(inventory:contains(saw) and inventory:contains(twine) and not inventory:contains(wood),
        "the fixture consumes the exact plank and keeps the exact tool and spool")
    settle(intent.jobId)

    local reading = item("Base.FishingMag1")
    reading.__class = "Literature"
    function reading:getLearnedRecipes() return { fishing, "Basic Mechanics", snare } end
    function reading:getModData() return { learnedRecipe = "UnknownDynamicRecipe" } end
    local skillBook = item("Base.BookFishing1")
    skillBook.__class = "Literature"
    function skillBook:getSkillTrained() return "Fishing" end
    function skillBook:getLearnedRecipes() return { fishing } end
    ISReadABook = { new = function(_, reader, supplied)
        return { character = reader, item = supplied, complete = function()
            reader.known[fishing], reader.known["Basic Mechanics"] = true, true
            effects = effects + 1
            return true
        end }
    end }
    local unknown = SC.TrapCraftWork.recipeLiterature(actor, reading)
    check(unknown and #unknown == 2 and unknown[1] == fishing and unknown[2] == "Basic Mechanics"
        and not SC.TrapCraftWork.recipeLiterature(actor, skillBook), "stock recipes and native license names qualify")
    local activity = {}
    check(SC_TEST_NATIVE_STARTERS.startRecipeReading(actor, {
        jobId = "read:camp", activity = activity, item = reading, validate = function() return true end,
        observe = function(new)
            observations = observations + 1
            return #new == 2 and new[1] == fishing and new[2] == "Basic Mechanics"
        end,
    }) and actions.ownsDowntimeAction(actor, activity), "stock reading retains downtime ownership")
    check(queue.current:complete() and queue.current:complete() and SC.TrapCraftWork.nativeRecipeKnown(actor, fishing)
        and not SC.TrapCraftWork.recipeLiterature(actor, reading) and effects == 2 and observations == 2,
        "the stock reading effect is proved once and a known title is skipped")
    settle("read:camp")

    local herbRecipe, fullType = "MakePlantainPoultice", "Base.PlantainCataplasm"
    local ingredients, worktop = { {}, {} }, {}
    local preparation = { getName = function() return herbRecipe end,
        getInputs = function() return ingredients end,
        getOutputs = function() return { {
            getIntAmount = function() return 1 end,
            getPossibleResultItems = function() return { { getFullName = function() return fullType end } } end,
        } } end,
        getRequiredSkillCount = function() return 0 end,
        getIndexForIO = function(_, input) return input == ingredients[1] and 0 or 1 end,
        getIOForIndex = function(_, index) return ingredients[index + 1] end,
    }
    recipes[herbRecipe], actor.known[herbRecipe] = preparation, true
    local mortar, leaves = item("Base.MortarPestle"), {}
    for index = 1, 5 do leaves[index] = item("Base.Plantain") end
    local reachable, passedToLogic, crafted = true, nil, nil
    LivingFellows.CampCraft.validSurface = function(worker, surface)
        return worker == actor and surface == worktop and reachable
    end
    HandcraftLogic.new = function(_, _, surface)
        passedToLogic = surface
        local logic = { selected = {} }
        function logic:setContainers() end
        function logic:setRecipe() end
        function logic:setTargetVariableInputRatio() end
        function logic:setManualSelectInputs() end
        function logic:clearManualInputs() end
        function logic:setManualInputsFor(entry, values) self.selected[entry] = values return true end
        function logic:canPerformCurrentRecipe()
            return passedToLogic == worktop and self.selected[ingredients[1]][1] == mortar
                and self.selected[ingredients[2]][5] == leaves[5]
        end
        return logic
    end
    ISHandcraftAction.new = function(_, worker, exactRecipe, _, surface, _, manual)
        local native = { character = worker, craftRecipe = exactRecipe, manualInputs = manual, isoObject = surface }
        function native:performRecipe()
            for _, leaf in ipairs(leaves) do inventory.items[leaf] = nil end
            crafted = item(fullType)
            self.logic = { getCreatedOutputItems = function(_, result) result:add(crafted) end }
        end
        return native
    end
    intent = { jobId = "camp:poultice", recipe = herbRecipe, output = fullType,
        inputs = { { mortar }, leaves },
        validate = function() return reachable end,
        observe = function(result) return result == crafted and inventory:contains(result) end,
    }
    check(not SC_TEST_NATIVE_STARTERS.startCampCraft(actor, intent) and not queue.current,
        "surface recipes refuse an otherwise valid input set with no worktop")
    intent.surface = worktop
    check(SC_TEST_NATIVE_STARTERS.startCampCraft(actor, intent) and queue.current.isoObject == worktop and passedToLogic == worktop,
        "both exact native surfaces receive the worktop")
    reachable = false
    check(not queue.current:performRecipe() and inventory:contains(leaves[1]),
        "lost worktop access before commit does not spend exact herbs")
    queue.current, queue.queue = nil, {}
    check(actions.workActionStatus(actor, intent.jobId) == "failed" and actions.finishWork(actor),
        "the rejected action settles before retry")
    reachable = true
    check(SC_TEST_NATIVE_STARTERS.startCampCraft(actor, intent) and queue.current:performRecipe() and crafted
        and inventory:contains(mortar) and not inventory:contains(leaves[5]),
        "one verified poultice and the exact retained mortar")
    settle(intent.jobId)
end)()

print("NATIVE_ACTION_CONTRACT_PASS checks=" .. tostring(checks))
