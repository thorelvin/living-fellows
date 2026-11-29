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
        return actions.startTrapping(actor, { operation = operation, jobId = "job:trap", item = supplied,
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

print("NATIVE_ACTION_CONTRACT_PASS checks=" .. tostring(checks))
