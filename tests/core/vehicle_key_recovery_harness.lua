-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local SC = LivingFellows
local function actionList()
    local list = { values = {} }
    function list:add(value) self.values[#self.values + 1] = value end
    function list:size() return #self.values end
    function list:get(index) return self.values[index + 1] end
    function list:contains(value)
        for _, candidate in ipairs(self.values) do if candidate == value then return true end end
        return false
    end
    function list:remove(value)
        for index, candidate in ipairs(self.values) do
            if candidate == value then table.remove(self.values, index) return true end
        end
        return false
    end
    return list
end

local square = { x = 0, y = 0, z = 0 }
function square:getX() return self.x end
function square:getY() return self.y end
function square:getZ() return self.z end

local actor = {
    __owned = true,
    __class = "IsoPlayer",
    data = {},
    square = square,
    forwardX = 1,
    forwardY = 0,
    characterActions = actionList(),
    endurance = 0.65,
    perks = { [Perks.Strength] = 5, [Perks.Fitness] = 5 },
    moodleLevels = {},
}
function actor:getModData() return self.data end
function actor:isDead() return self.dead == true end
function actor:isOnDeathDone() return self.deathDone == true end
function actor:getSquare() return self.square end
function actor:getCurrentSquare() return self.square end
function actor:getX() return self.px or (self.square.x + 0.5) end
function actor:getY() return self.py or (self.square.y + 0.5) end
function actor:getZ() return self.square.z end
function actor:getInventory()
    return { getItems = function() return {} end }
end
local actorBody = {}
function actorBody:getHealth() return 100 end
function actorBody:getOverallBodyHealth() return 100 end
function actorBody:isInfected() return false end
function actor:getBodyDamage()
    return not self.bodyUnavailable and actorBody or nil
end
function actor:getStats()
    local owner = self
    return {
        get = function(_, stat)
            if stat == CharacterStat.ENDURANCE then return owner.endurance end
            return 0
        end,
    }
end
function actor:getPerkLevel(perk) return self.perks[perk] or 0 end
function actor:getMoodles()
    local owner = self
    return {
        getMoodleLevel = function(_, moodle) return owner.moodleLevels[moodle] or 0 end,
    }
end
function actor:getXp() return {} end
function actor:getEmitter() return {} end
function actor:getVisual() return {} end
function actor:getForwardDirectionX() return self.forwardX end
function actor:getForwardDirectionY() return self.forwardY end
function actor:CanSee(target)
    return target ~= nil and target.hidden ~= true
end
function actor:faceLocationF(x, y)
    local dx, dy = x - self:getX(), y - self:getY()
    local length = math.sqrt(dx * dx + dy * dy)
    self.forwardX, self.forwardY = dx / length, dy / length
    self.turning = true
    return true
end
function actor:playEmote(emote) self.lastEmote = emote return true end
function actor:isTurning() return self.turning == true end
function actor:getCharacterActions() return self.characterActions end
function actor:reportEvent(event)
    self.lastEvent = event
    if event == "EventSitOnGround" then self.groundSitting = true end
end
function actor:getVehicle() return self.vehicle end
function actor:canStandAt() return true end
function actor:isCompanionMovementClear()
    return self.continuousCollisionBlocked ~= true
end
function actor:setForwardDirection(x, y) self.forwardX, self.forwardY = x, y end
function actor:setRunning(value) self.running = value end
function actor:setSprinting(value) self.sprinting = value end
function actor:setSneaking(value)
    self.sneakSetCalls = (self.sneakSetCalls or 0) + 1
    self.sneaking = value
end
function actor:isRunning() return self.running == true end
function actor:isSprinting() return self.sprinting == true end
function actor:isSneaking() return self.sneaking == true end
function actor:hasFootInjury() return self.footInjury == true end
function actor:getSneakLimpSpeedScale() return self.limpSpeedScale or 1 end
function actor:setMoving(value) self.moving = value end
function actor:isMoving() return self.moving == true end
function actor:setIsAiming(value) self.aiming = value == true end
function actor:isAiming() return self.aiming == true end
function actor:setCompanionTacticalMovement(enabled, strafeX, strafeY)
    self.tacticalMovement = enabled == true
    self.strafeX = tonumber(strafeX) or 0
    self.strafeY = tonumber(strafeY) or 0
    self.aiming = enabled == true
    return true
end
function actor:setReading(value) self.reading = value == true end
function actor:resetModelNextFrame() self.modelResetCount = (self.modelResetCount or 0) + 1 end
function actor:faceThisObject(value)
    if value and value.getX and value.getY then return self:faceLocationF(value:getX(), value:getY()) end
    return false
end
function actor:MoveForward(distance, x, y)
    self.px = self:getX() + x * distance
    self.py = self:getY() + y * distance
end
function actor:setPrimaryHandItem(item) self.primaryHand = item end
function actor:getPrimaryHandItem() return self.primaryHand end
function actor:setSecondaryHandItem(item) self.secondaryHand = item end
function actor:getSecondaryHandItem() return self.secondaryHand end
function actor:setAimAtFloor(value) self.aimAtFloor = value end
function actor:isAimAtFloor() return self.aimAtFloor == true end
function actor:setCompanionFloorAttackInput(enabled, stomp)
    self.floorInput, self.stompInput = enabled == true, stomp == true
    return true
end
function actor:setCompanionAimTarget(value) self.companionAimTarget = value end
function actor:setCompanionFloorTarget(value) self.targetOnGround = value end
function actor:getCompanionAttackCollisionSerial()
    return self.companionAttackCollisionSerial or 0
end
function actor:getCompanionAttackCollisionHitCount()
    return self.companionAttackCollisionHitCount or 0
end
function actor:getCompanionAttackCollisionTarget()
    return self.companionAttackCollisionTarget
end
function actor:didCompanionAttackCollisionHitTarget()
    return self.companionAttackCollisionTargetHit == true
end
-- CB-09: the bridge publishes a terminal receipt on both the completing and
-- the throwing path, on counters kept separate from the completed-hit serial.
function actor:getCompanionAttackAttemptSerial()
    return self.companionAttackAttemptSerial or 0
end
function actor:getCompanionAttackReceiptSerial()
    return self.companionAttackReceiptSerial or 0
end
function actor:getCompanionAttackReceiptOutcome()
    return self.companionAttackReceiptOutcome or "none"
end
function actor:getCompanionAttackReceiptCause()
    return self.companionAttackReceiptCause or ""
end
local bareHandsWeapon = {
    __class = "HandWeapon",
    getType = function() return "BareHands" end,
    getFullType = function() return "Base.BareHands" end,
}
actor.bareHandsWeapon = bareHandsWeapon
function actor:getUseHandWeapon() return self.useHandWeapon end
function actor:getWornItems()
    local owner = self
    local entries = owner.wornShoes and { owner.wornShoes } or {}
    return {
        size = function() return #entries end,
        get = function(_, index)
            local candidate = entries[index + 1]
            if not candidate then return nil end
            return {
                getItem = function() return candidate end,
                getLocation = function() return "Shoes" end,
            }
        end,
    }
end
function actor:getWornItem() return self.wornShoes end
function actor:setDoShove(value) self.doShove = value == true end
function actor:isDoShove() return self.doShove == true end
function actor:setDoGrapple(value) self.doGrapple = value == true end
function actor:isDoGrapple() return self.doGrapple == true end
function actor:setAuthorizeShoveStomp(value) self.authorizedHandToHand = value == true end
function actor:setAuthorizedHandToHandAction(value)
    self.authorizedHandToHandAction = value == true
end
function actor:isAuthorizedHandToHandAction()
    if self.authorizedHandToHandAction == nil then return true end
    return self.authorizedHandToHandAction == true
end
function actor:setAuthorizedHandToHand(value) self.authorizedHandToHand = value == true end
function actor:isAuthorizedHandToHand()
    if self.authorizedHandToHand == nil then return true end
    return self.authorizedHandToHand == true
end
function actor:setAttackType(value) self.attackType = value end
function actor:CanAttack()
    self.canAttackCalls = (self.canAttackCalls or 0) + 1
    if self.attackStarted == true or self.attackModelReady == false then return false end
    self.useHandWeapon = self.doShove and self.bareHandsWeapon or self.primaryHand
    return true
end
function actor:DoAttack()
    self.doAttackCalls = (self.doAttackCalls or 0) + 1
    if not self:isAuthorizedHandToHandAction() then return false end
    self.attackStarted = true
    return false
end
function actor:isAttackStarted() return self.attackStarted == true end
function actor:getMeleeDelay() return self.meleeDelay or 0 end
function actor:getRecoilDelay() return self.recoilDelay or 0 end
function actor:setCompanionMovementTarget(x, y, z, tolerance, ttlMs)
    self.movementTarget = { x = x, y = y, z = z, tolerance = tolerance, ttlMs = ttlMs }
    return true
end
function actor:setKnockedDown(value) self.knockedDown = value end
function actor:isKnockedDown() return self.knockedDown == true end
function actor:setSitOnFurnitureObject(value) self.seatObject = value end
function actor:getSitOnFurnitureObject() return self.seatObject end
function actor:setSittingOnFurniture(value) self.sitting = value end
function actor:isSittingOnFurniture() return self.sitting == true end
function actor:getCurrentActionContextStateName() return self.actionContextName or "idle" end
function actor:isOnBed() return self.onBed == true end
function actor:setOnBed(value) self.onBed = value == true end
function actor:setbOnBed(value) self.onBed = value == true end
function actor:isSitOnGround() return self.groundSitting == true end
function actor:setVariable(name, value)
    self.lastVariable, self.lastVariableValue = name, value
    if name == "forceGetUp" and value == true then self.groundSitting = false end
end

local pathBehavior = {}
pathBehavior.pathNextIsSet = true
pathBehavior.pathNextX = 1.5
pathBehavior.pathNextY = 0.5
function pathBehavior:pathToLocationF(x, y, z)
    self.x, self.y, self.z, self.cancelled = x, y, z, false
    self.startCount = (self.startCount or 0) + 1
end
function pathBehavior:isTargetLocation(x, y, z)
    return self.x == x and self.y == y and self.z == z
end
function pathBehavior:cancel() self.cancelled = true end
function pathBehavior:shouldBeMoving() return self.cancelled ~= true and self.x ~= nil end
function pathBehavior:hasStartedMoving() return self.startedMoving == true end
function pathBehavior:isTurningToObstacle() return self.turning == true end
function pathBehavior:isMovingUsingPathFind() return self.usingPath == true end
function pathBehavior:allowTurnAnimation() return true end
function pathBehavior:isStrafing() return false end
function pathBehavior:pathToNearestTable(locations)
    self.nearestLocations, self.cancelled = locations, false
    self.x, self.y, self.z = locations[1], locations[2], locations[3]
end
function actor:getPathFindBehavior2() return pathBehavior end
function actor:pathToLocationF(x, y, z)
    pathBehavior:pathToLocationF(x, y, z)
    self.moving = true
end
function actor:bridgePathToNearest(locations)
    pathBehavior:pathToNearestTable(locations)
    self.moving = true
    return true
end


local needsParts = {}
function needsParts:size() return 0 end
function needsParts:get() return nil end
local needsBody = { health = 100, infected = false, infectionTime = -1, mortality = -1 }
function needsBody:getHealth() return self.health end
function needsBody:getOverallBodyHealth() return self.health end
function needsBody:isInfected() return self.infected end
function needsBody:getInfectionTime() return self.infectionTime end
function needsBody:getInfectionMortalityDuration() return self.mortality end
function needsBody:getApparentInfectionLevel() return 0 end
function needsBody:getBodyParts() return needsParts end
function needsBody:setInfected(value) self.infected = value end
function needsBody:setInfectionTime(value) self.infectionTime = value end
function needsBody:setInfectionMortalityDuration(value) self.mortality = value end
function needsBody:setOverallBodyHealth(value) self.health = value end

;(function()
    -- The car key belongs to the committed on-foot restore, never a spawn
    -- initializer that can still fail and dispose its actor.
    local oldCell, oldRestore = getCell, SC.Commands.restore
    local oldBegin, oldIndexRelease = SC.Actor.beginSpawn, SC.InventoryIndex.release
    local cars, serial, selected = actionList(), 0, nil
    local provider = { testOnly = true, kind = "iso-companion" }
    function provider:isActor(value) return value and value.__keyActor and value.__owned == true end
    function provider:spawn() selected.actor.__owned = true return selected.actor end
    function provider:remove(value) value.__owned = false return true end
    function provider:cancelSpawn() return true end
    getCell = function()
        return { getVehicles = function() return cars end, getGridSquare = function() return square end }
    end
    SC.Commands.restore = function(value, record)
        if value.failCommit then return false, "injected post-initialize failure" end
        local ok, why = oldRestore(value, record)
        if ok then value.committed = true end
        return ok, why
    end
    check(SC.Actor._setProviderForTests(provider), "key recovery provider installed")
    local function container()
        local value = { items = actionList(), adds = 0 }
        function value:getItems()
            if self.readFailure then error("injected item-list read failure") end
            return self.items
        end
        function value:Remove(item)
            self.items:remove(item)
            if item.container == self then item.container = nil end
        end
        function value:haveThisKeyId(id)
            for _, item in ipairs(self.items.values) do
                if item.keyId == id then return item end
            end
            return nil
        end
        function value:AddItem(item)
            if item ~= self.trackedKey then error("fixture accepts only its existing ignition key") end
            if item == self.trackedKey then
                self.adds = self.adds + 1
                if self.beforeAdd then self.beforeAdd() end
            end
            if self.reject then error("injected source rejection") end
            if self.mode == "duplicate" then return self.duplicate end
            if item.container then item.container:Remove(item) end
            if self.mode == "detach_throw" then
                if self.afterDetach then self.afterDetach() end
                error("injected detached transfer failure")
            end
            item.container = self
            self.items:add(item)
            if self.mode == "readback_throw" then self.readFailure = true end
            if self.mode == "move_wrong" then return self.duplicate end
            return item
        end
        return value
    end
    local function fixture(label, mode)
        serial = serial + 1
        local source, target = container(), container()
        local key = { id = 70000 + serial, keyId = 80000 + serial }
        function key:getID() return self.id end
        function key:getKeyId() return self.keyId end
        function key:getContainer() return self.container end
        key.container = source source.items:add(key)
        source.trackedKey, target.trackedKey = key, key
        target.mode, target.duplicate = mode, { id = key.id, keyId = -1 }
        local car = { sqlId = 90000 + serial, hotSaves = 0, occupants = {} }
        function car:getSqlId() return self.sqlId end
        function car:getDriver() return self.occupants[0] end
        function car:getMaxPassengers() return 4 end
        function car:getCharacter(seat) return self.occupants[seat] end
        function car:getKeyId() return key.keyId end
        function car:getCurrentKey() return source.items:get(0) end
        function car:isKeysInIgnition() return source.items:size() > 0 end
        function car:flagForHotSave() self.hotSaves = self.hotSaves + 1 end
        cars:add(car)
        local value = setmetatable({ __keyActor = true, __owned = false, __class = "IsoPlayer",
            data = {}, square = square, characterActions = actionList(), endurance = 1,
            perks = {}, moodleLevels = {}, dead = false, bodyUnavailable = false,
        }, { __index = actor })
        function value:getInventory() return target end
        function value:getVehicle() return nil end
        local body = setmetatable({ health = 100, infected = false, infectionTime = -1, mortality = -1 },
            { __index = needsBody })
        function value:getBodyDamage() return body end
        function value:getHealth() return self.health or 100 end
        function value:setHealth(amount) self.health = amount end
        function value:getWornItems() return actionList() end
        function value:getPrimaryHandItem() return rawget(self, "primaryHand") end
        function value:getSecondaryHandItem() return rawget(self, "secondaryHand") end
        local saved = { id = "sc-key-" .. label .. "-" .. tostring(serial), recruited = true,
            identity = { forename = "Key", surname = "Recovery" },
            position = { x = 0, y = 0, z = 0 }, inventory = {}, skills = {}, vitals = {}, order = {},
            vehicle = { stored = false, seat = 0, vehicle = { sqlId = car.sqlId } },
        }
        local result = { actor = value, saved = saved, source = source, target = target,
            key = key, car = car }
        target.beforeAdd = function()
            result.postCommit = value.committed and SC.Registry.byId(saved.id).actor == value
            local ready = SC.Vehicle.validateDriverKeyRecovery()
            local savedDuringMove, reason = SC.Persistence.save({})
            result.saveGuard = not ready and not savedDuringMove
                and string.find(tostring(reason), "driver key recovery is unresolved", 1, true)
            result.saveReason = reason
        end
        selected = result
        return result
    end
    local function restore(value, direct)
        selected = value
        if direct then SC.Actor.beginSpawn = nil end
        local restored, why = SC.Persistence.restoreAt(value.saved, square)
        SC.Actor.beginSpawn = oldBegin
        check(restored == value.actor, "actual restore commits key fixture: " .. tostring(why))
        return restored
    end
    local function destination(value)
        return value.key.container == value.target and value.target.items:contains(value.key)
            and not value.source.items:contains(value.key) and value.car:getCurrentKey() == nil
            and value.car:isKeysInIgnition() == false
    end
    local function source(value)
        return value.key.container == value.source and value.source.items:contains(value.key)
            and not value.target.items:contains(value.key) and value.car:getCurrentKey() == value.key
    end
    local function retire(value)
        value.target.mode, value.target.readFailure, value.source.reject = nil, false, false
        value.car.occupants = {}
        local settled, why = SC.Vehicle.prepareDriverKeyReset(value.actor)
        check(settled, "key recovery settles before retirement: " .. tostring(value.saved.id)
            .. ":" .. tostring(why) .. " source=" .. tostring(value.source.items:size())
            .. " target=" .. tostring(value.target.items:size()) .. " adds=" .. tostring(value.source.adds))
        check(SC.Actor.remove(value.actor), "key restore fixture retires safely")
        cars:remove(value.car)
    end
    local sync = fixture("sync") restore(sync, true)
    check(destination(sync) and sync.target.adds == 1 and sync.car.hotSaves == 1,
        "synchronous spawn transfers the exact ignition item once and hot-saves its empty source: "
            .. tostring(sync.target.adds) .. "/" .. tostring(sync.car.hotSaves)
            .. " source=" .. tostring(source(sync)))
    check(sync.postCommit and sync.saveGuard,
        "key transfer follows full commit and blocks reentrant saves: " .. tostring(sync.saveReason))
    retire(sync)
    local parked = fixture("parked-key") restore(parked)
    parked.car.occupants[0] = parked.actor
    function parked.car:setKeysInIgnition(value)
        assert(value and self:getDriver() == parked.actor)
        parked.source:AddItem(parked.key)
    end
    check(SC.Vehicle.leaveDriverKeyInIgnition(parked.actor, parked.car) and source(parked),
        "parking inserts the exact carried item in the ignition and empties its prior container")
    local writes = parked.source.adds
    check(SC.Vehicle.leaveDriverKeyInIgnition(parked.actor, parked.car) and parked.source.adds == writes,
        "a repeated unload pulse leaves the key in place")
    retire(parked)

    local insertFailed = fixture("park-key-rollback") restore(insertFailed)
    insertFailed.car.occupants[0] = insertFailed.actor
    function insertFailed.car:setKeysInIgnition()
        insertFailed.target:Remove(insertFailed.key)
    end
    local left, failure = SC.Vehicle.leaveDriverKeyInIgnition(insertFailed.actor, insertFailed.car)
    check(not left and failure == "ignition_key_insert_failed" and destination(insertFailed),
        "an interrupted native insertion restores the exact key to the driver's inventory")
    retire(insertFailed)
    local ready = fixture("ready") restore(ready)
    check(destination(ready) and ready.target.adds == 1,
        "ready-ticket restore recovers the same existing ignition key")
    retire(ready)
    local failed = fixture("commit-failure") failed.actor.failCommit = true
    local failedActor = SC.Persistence.restoreAt(failed.saved, square)
    check(failedActor == nil and source(failed) and failed.target.adds == 0,
        "failure after native inventory initialization leaves the car key untouched")
    cars:remove(failed.car)

    local async = fixture("async")
    provider.requestSpawn = function() provider.polls = 0 return 700 end
    provider.pollSpawn = function()
        provider.polls = provider.polls + 1
        if provider.polls == 1 then return nil, "spawn_pending" end
        selected.actor.__owned = true return selected.actor
    end
    SC.Persistence.reset()
    local store = SC_TEST_SET_WORLD_STORE({ document = { schema = SC.Identity.saveSchema,
        companions = { [async.saved.id] = async.saved } } })
    local keyPlayer = { getModData = function() return store end }
    check(SC.Persistence.restore(keyPlayer) and source(async) and async.target.adds == 0,
        "deferred restore keeps the real ignition key until its spawn commits")
    SC.Persistence.restorePulse(keyPlayer)
    check(destination(async) and async.actor.committed and async.target.adds == 1
            and not SC.Persistence.isPending(async.saved.id),
        "actual deferred restore-pulse completion recovers its exact ignition key")
    provider.requestSpawn, provider.pollSpawn = nil, nil
    retire(async)
    SC.Persistence.reset()

    local duplicate = fixture("duplicate", "duplicate") restore(duplicate)
    check(source(duplicate) and duplicate.car.hotSaves == 0,
        "duplicate-ID AddItem returning another item never consumes the original ignition key")
    for _ = 1, 8 do SC_TEST_CLOCK = SC_TEST_CLOCK + 31000 SC.Vehicle.restorePulse() end
    check(duplicate.target.adds == 6 and source(duplicate) and SC.Vehicle.validateDriverKeyRecovery(),
        "safe duplicate-ID retries stop after the initial attempt plus five retries")
    retire(duplicate)
    local wrong = fixture("wrong-result", "move_wrong") restore(wrong)
    check(source(wrong) and wrong.source.adds == 1 and wrong.car.hotSaves == 0,
        "a transfer returning the wrong item compensates the exact moved key to ignition")
    retire(wrong)
    local partial = fixture("partial", "detach_throw") partial.source.reject = true restore(partial)
    check(partial.key.container == nil and not SC.Vehicle.validateDriverKeyRecovery()
            and not SC.Vehicle.releaseActor(partial.actor) and not SC.Vehicle.reset()
            and not SC.Persistence.prepareReset(),
        "a detached key with failed rollback blocks save/reset/retirement and retains recovery authority")
    partial.source.reject, partial.target.mode = false, nil
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000 SC.Vehicle.restorePulse()
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000 SC.Vehicle.restorePulse()
    check(destination(partial) and partial.car.hotSaves == 1 and SC.Vehicle.validateDriverKeyRecovery(),
        "a retained partial transfer rolls back then recovers without respawning its committed actor")
    retire(partial)
    local unreadable = fixture("readback", "readback_throw") unreadable.source.reject = true restore(unreadable)
    local adds = unreadable.target.adds
    unreadable.target.readFailure, unreadable.target.mode, unreadable.source.reject = false, nil, false
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000 SC.Vehicle.restorePulse()
    check(destination(unreadable) and unreadable.target.adds == adds and unreadable.car.hotSaves == 1,
        "readback recovery verifies a completed destination without moving the exact key again")
    retire(unreadable)
    local indexFailure = fixture("index")
    SC.InventoryIndex.release = function() error("injected index-release failure") end
    restore(indexFailure)
    check(destination(indexFailure) and SC.Vehicle.validateDriverKeyRecovery(),
        "post-hot-save index failure retains a safe destination without blocking unrelated saves")
    SC.InventoryIndex.release = oldIndexRelease
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000 SC.Vehicle.restorePulse()
    check(indexFailure.target.adds == 1 and indexFailure.car.hotSaves == 1,
        "index cleanup retry repeats neither the key move nor its completed hot-save")
    retire(indexFailure)
    local passenger = fixture("passenger") passenger.car.occupants[1] = { __class = "IsoPlayer" }
    restore(passenger)
    check(source(passenger) and passenger.target.adds == 0,
        "a player passenger prevents taking the car's ignition key")
    retire(passenger)
    local laterPassenger = fixture("later-passenger", "duplicate") restore(laterPassenger)
    laterPassenger.car.occupants[1] = { __class = "IsoPlayer" }
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000 SC.Vehicle.restorePulse()
    check(source(laterPassenger) and laterPassenger.target.adds == 1,
        "a passenger boarding before retry prevents another ignition-key mutation")
    retire(laterPassenger)
    local replacement = fixture("replacement", "detach_throw")
    local otherKey = { keyId = -1, container = replacement.source }
    replacement.target.afterDetach = function() replacement.source.items:add(otherKey) end
    restore(replacement)
    check(replacement.key.container == nil and replacement.car:getCurrentKey() == otherKey
            and replacement.source.adds == 0 and not SC.Vehicle.prepareDriverKeyReset(replacement.actor),
        "rollback never inserts the old key into an ignition that acquired another key")
    replacement.source:Remove(otherKey)
    replacement.target.afterDetach = nil
    retire(replacement)
    local held = fixture("already-held")
    held.target.haveThisKeyId = function() return { keyId = held.key.keyId } end
    restore(held)
    check(source(held) and held.target.adds == 0,
        "a restored actor already holding a working car key leaves the ignition item untouched")
    retire(held)
    local invalidKeyId = fixture("key-id")
    invalidKeyId.car.getKeyId = function() error("injected key ID read failure") end
    local queried = 0
    invalidKeyId.target.haveThisKeyId = function() queried = queried + 1 return nil end
    restore(invalidKeyId)
    check(queried == 0 and source(invalidKeyId) and invalidKeyId.target.adds == 0,
        "an unreadable car key ID cannot reach the native haveThisKeyId query")
    retire(invalidKeyId)
    local unloaded = fixture("unloaded") cars:remove(unloaded.car) restore(unloaded)
    check(source(unloaded) and unloaded.target.adds == 0,
        "saved-position fallback for an unloaded car never fabricates or takes a key")
    retire(unloaded)
    local pulseFixtures = {}
    for index = 1, 5 do
        local value = fixture("pulse-" .. tostring(index), "duplicate")
        restore(value) pulseFixtures[#pulseFixtures + 1] = value
    end
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000 SC.Vehicle.restorePulse()
    local attempted = 0
    for _, value in ipairs(pulseFixtures) do attempted = attempted + value.target.adds - 1 end
    check(attempted == 4, "driver key recovery performs at most four actor retries per pulse")
    for _, value in ipairs(pulseFixtures) do retire(value) end
    SC.Commands.restore, SC.Actor.beginSpawn, SC.InventoryIndex.release = oldRestore, oldBegin, oldIndexRelease
    getCell = oldCell
    SC.Actor._setProviderForTests(nil)
end)()

do
    local Vehicle, Supervisor = SC.Vehicle, SC.ActionSupervisor
    local oldCompanion, oldIdOf, oldNavigation = SC.Actor.isCompanion, SC.Registry.idOf, SC.Navigation
    local boarder = setmetatable({ id = "sc-expedition-boarder", data = {}, square = square,
        characterActions = actionList() }, { __index = actor })
    local car = { occupants = {} }
    function car:getId() return 20 end
    function car:getSqlId() return 871 end
    function car:getScriptName() return "Base.CarNormal" end
    function car:getX() return 12 end
    function car:getY() return 12 end
    function car:getZ() return 0 end
    function car:getCurrentSpeedKmHour() return 0 end
    function car:getMaxPassengers() return 4 end
    function car:isSeatInstalled(seat) return seat >= 0 and seat < 4 end
    function car:isSeatOccupied(seat) return self.occupants[seat] ~= nil end
    SC.Actor.isCompanion = function(value) return value == boarder or oldCompanion(value) end
    SC.Registry.idOf = function(value) return value == boarder and boarder.id or oldIdOf(value) end
    local route, cancelledRoutes = nil, 0
    SC.Navigation = {
        peek = function(value) assert(value == boarder) return route end,
        cancel = function(value)
            assert(value == boarder)
            route, cancelledRoutes = nil, cancelledRoutes + 1
            return true
        end,
    }
    local function begin(scope)
        return Vehicle.beginBoarding(boarder, car, 0, { driverSeat = true, expeditionBoardingId = scope })
    end
    local function cancel(scope, sqlId, script, seat)
        return Vehicle.cancelExpeditionBoarding(boarder, sqlId or 871, script or "Base.CarNormal",
            seat or 0, scope, "expedition_car_abandoned")
    end
    local foreign = assert(begin(nil))
    local conflicting, issue = begin("forest-party")
    check(not conflicting and issue == "deferred:vehicle_boarding_owned_elsewhere"
        and Supervisor.isCurrent(foreign.supervisorToken) and cancel("forest-party"),
        "a trip cannot claim another order's existing seat action")
    check(Vehicle.isSeatReserved(car, 0) and Supervisor.isCurrent(foreign.supervisorToken),
        "cancelling a nonmatching scope preserves the foreign token and reservation")
    assert(Vehicle.cancelTransaction(boarder, "fixture_next_case"))

    local trip = assert(begin("forest-party"))
    local token = trip.supervisorToken
    route = { actionTokenSerial = token.serial, goalAction = "approach_vehicle" }
    check(cancel(nil) and cancel("later-party") and cancel("forest-party", 872)
        and cancel("forest-party", 871, "Base.Van") and cancel("forest-party", 871, "Base.CarNormal", 1)
        and Supervisor.isCurrent(token) and Vehicle.isSeatReserved(car, 0) and route ~= nil,
        "only the trip, SQL vehicle, script and assigned seat can authorize release")
    boarder.vehicle = car
    check(not cancel("forest-party") and Supervisor.isCurrent(token) and cancelledRoutes == 0,
        "native occupancy refuses cancellation while the companion is seated")
    boarder.vehicle = nil
    local originalCancel = Supervisor.cancel
    Supervisor.cancel = function() return false, "fixture_pending_cancel" end
    local released, why = cancel("forest-party")
    check(not released and why == "fixture_pending_cancel" and Supervisor.isCurrent(token) and route ~= nil,
        "a rejected cancellation keeps the matching route and propagates the native reason")
    Supervisor.cancel = originalCancel
    local nativeSqlId = car.getSqlId
    car.getSqlId = function() error("unloaded vehicle handle") end
    released = cancel("forest-party")
    car.getSqlId = nativeSqlId
    check(released and not Vehicle.isSeatReserved(car, 0) and not Supervisor.isCurrent(token)
        and route == nil and cancelledRoutes == 1,
        "stored SQL identity releases the real seat, token and its route even when the native handle unloads")
    check(cancel("forest-party") and cancelledRoutes == 1, "repeated rollback is harmless")

    trip = assert(begin("forest-party"))
    token = trip.supervisorToken
    route = { actionTokenSerial = token.serial + 1, goalAction = "rally_vehicle" }
    check(cancel("forest-party") and not Vehicle.isSeatReserved(car, 0)
        and route ~= nil and cancelledRoutes == 1, "a foreign route survives an exact transaction cancellation")

    trip = assert(begin("forest-party"))
    token = trip.supervisorToken
    assert(Supervisor.transition(token, "committing"))
    released, why = cancel("forest-party")
    check(not released and why == "expedition_boarding_commit_pending"
        and Supervisor.isCurrent(token) and Vehicle.isSeatReserved(car, 0),
        "native boarding commit keeps ownership until the verified outcome")
    assert(Vehicle.cancelTransaction(boarder, "fixture_next_case"))

    trip = assert(begin("forest-party"))
    token = trip.supervisorToken
    route = { actionTokenSerial = token.serial, goalAction = "rally_vehicle" }
    local newer
    Supervisor.cancel = function(...)
        local okay, reason = originalCancel(...)
        if okay then
            newer = assert(Supervisor.begin(boarder, { owner = "medical", action = "bandage",
                priority = Supervisor.Priority.SURVIVAL }))
        end
        return okay, reason
    end
    released = cancel("forest-party")
    Supervisor.cancel = originalCancel
    check(released and Supervisor.isCurrent(newer) and route ~= nil and cancelledRoutes == 1,
        "cleanup never stops the actor after a replacement takes ownership")
    assert(Supervisor.cancel(boarder, "fixture_completed", nil, true))
    local active, oldClock = 10500, SC.GameplayUtil.activeNowMs
    SC.GameplayUtil.activeNowMs = function() return active end
    local boarding = assert(begin("forest-party"))
    token = boarding.supervisorToken
    SC_TEST_CLOCK = SC_TEST_CLOCK + 2514000
    Supervisor.update(boarder)
    check(Supervisor.isCurrent(token) and Vehicle.isSeatReserved(car, 0),
        "an expedition approach token and its exact seat survive a wall gap")
    active = active + 59000
    assert(Supervisor.progress(token, "next_safe_tile"))
    active = active + 60000
    Supervisor.update(boarder)
    check(Supervisor.isCurrent(token), "real movement restarts the active approach inactivity deadline")
    active = active + 1
    Supervisor.update(boarder)
    check(not Supervisor.isCurrent(token) and not Vehicle.isSeatReserved(car, 0),
        "a genuine active-time boarding stall still cancels the action and frees its seat")
    SC.GameplayUtil.activeNowMs = oldClock
    SC.Actor.isCompanion, SC.Registry.idOf, SC.Navigation = oldCompanion, oldIdOf, oldNavigation
end

do
    local Vehicle, Supervisor = SC.Vehicle, SC.ActionSupervisor
    local oldCompanion, oldId = SC.Actor.isCompanion, SC.Registry.idOf
    local oldStop, oldRecover, oldReport = SC.Actor.stop, SC.Actor.recover, SC.Diagnostics.report
    local outside = { x = 12, y = 13, z = 0 }
    function outside:getX() return self.x end
    function outside:getY() return self.y end
    function outside:getZ() return self.z end
    function outside:isSolid() return false end
    function outside:isSolidTrans() return false end
    function outside:TreatAsSolidFloor() return true end
    function outside:isFree() return true end
    function outside:getVehicleContainer() return nil end
    function outside:haveFire() return self.fire == true end
    function outside:has(flag) return self.water == true and flag == IsoFlagType.water end
    local car = { occupants = {}, animation = {}, inside = 0, exitCalls = 0, speed = 0, sounds = 0 }
    function car:getId() return 27 end
    function car:getSqlId() return 891 end
    function car:getScriptName() return "Base.CarNormal" end
    function car:getX() return 12 end
    function car:getY() return 12 end
    function car:getZ() return 0 end
    function car:getSquare() return outside end
    function car:getCell() return { getGridSquare = function() return outside end } end
    function car:getCurrentSpeedKmHour() return self.speed end
    function car:getMaxPassengers() return 2 end
    function car:isSeatInstalled(seat) return seat >= 0 and seat < 2 end
    function car:isSeatOccupied(seat) return self.occupants[seat] ~= nil end
    function car:getCharacter(seat) return self.occupants[seat] end
    function car:getSeat(who) return self.occupants[0] == who and 0 or self.occupants[1] == who and 1 or -1 end
    function car:getEnterSeatDistance() return 1 end
    function car:getPassengerPosition() return {} end
    function car:setCharacterPosition(_, _, position)
        assert(position == "inside")
        self.inside = self.inside + 1
    end
    function car:transmitCharacterPosition() end
    function car:playPassengerSound() self.sounds = self.sounds + 1 end
    function car:playPassengerAnim(seat, name) self.animation[seat] = name end
    function car:enter(seat, who) self.occupants[seat], who.vehicle = who, self; return true end
    function car:exit(who)
        local seat = self:getSeat(who)
        if seat < 0 then return false end
        self.occupants[seat], who.vehicle = nil, nil
        self.exitCalls = self.exitCalls + 1
        return true
    end
    local function newRider(name)
        local rider = setmetatable({ id = "sc-seat-" .. name, nativeSeatFixture = true, data = {}, vars = {},
            px = 12.5, py = 12.5, square = outside }, { __index = actor })
        function rider:setVariable(name, value) self.vars[name] = value end
        function rider:getVariableString(name) return self.vars[name] end
        function rider:clearVariable(name) self.vars[name] = nil end
        return rider
    end
    SC.Actor.isCompanion = function(who) return who and who.nativeSeatFixture or oldCompanion(who) end
    SC.Registry.idOf = function(who) return who and who.nativeSeatFixture and who.id or oldId(who) end
    SC.Actor.stop = function(who) if who.nativeSeatFixture then return true end; return oldStop(who) end
    SC.Actor.recover = function(who, target)
        if who.nativeSeatFixture then who.square = target; return true end
        return oldRecover(who, target)
    end
    local timeouts = 0
    SC.Diagnostics.report = function(category, ...)
        if category == "vehicle-boarding-seat_animation_timeout" then timeouts = timeouts + 1 end
        return oldReport(category, ...)
    end
    local rider = newRider("passenger")
    local success, why = Vehicle.board(rider, car, 1)
    check(success and why == "native_seat" and car:getCharacter(1) == rider
        and rider.vars.bEnteringVehicle == "true" and car.inside == 0 and Vehicle.seatAnimationPending(car),
        "board returns verified native occupancy while stock enter still owns presentation")
    Vehicle.tickSeatAnimations()
    check(car.animation[1] == "enter" and car.inside == 0 and car.sounds == 1,
        "a stock enter pulse does not finalize position or replay sound early")
    rider.vars.EnterAnimationFinished = "true"
    Vehicle.tickSeatAnimations()
    check(not Vehicle.seatAnimationPending(car) and not rider.vars.bEnteringVehicle
        and not rider.vars.EnterAnimationFinished and car.animation[1] == "idle" and car.inside == 1,
        "exact stock completion settles the same occupied seat once")
    success, why = Vehicle.exit(rider, car, 1)
    check(not success and why == Vehicle.EXIT_ANIMATING and rider.vehicle == car and car.exitCalls == 0
        and rider.vars.bExitingVehicle == "true" and Supervisor.current(rider),
        "ordinary exit leaves the exact seat occupied for the stock clip")
    Vehicle.tickSeatAnimations()
    check(car.animation[1] == "exit" and car.exitCalls == 0 and car.sounds == 2,
        "an incomplete exit cannot physically exit early")
    rider.vars.ExitAnimationFinished = "true"
    Vehicle.tickSeatAnimations()
    check(not rider.vehicle and car:getCharacter(1) == nil and car.exitCalls == 1
        and not Vehicle.seatAnimationPending(car) and not Supervisor.current(rider),
        "stock completion physically clears the native seat and supervisor once")
    check(Vehicle.exit(rider, car, 1) and not Vehicle.exit(rider, car, 1) and car.exitCalls == 1,
        "a polling caller can acknowledge only the exact completed exit once")
    local fallback = newRider("deadline")
    check(Vehicle.boardDriver(fallback, car), "the driver seat also starts native get-in")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 3999
    Vehicle.tickSeatAnimations()
    check(Vehicle.seatAnimationPending(car) and timeouts == 0, "fallback waits for the full four seconds")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1
    Vehicle.tickSeatAnimations()
    check(not Vehicle.seatAnimationPending(car) and timeouts == 1 and car:getCharacter(0) == fallback,
        "missing native completion settles the exact driver at the deadline")
    check(select(2, Vehicle.exit(fallback, car, 0)) == Vehicle.EXIT_ANIMATING, "driver begins an ordinary stock exit")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 4000
    Vehicle.tickSeatAnimations()
    check(not fallback.vehicle and timeouts == 1 and car.exitCalls == 2,
        "the exit fallback finishes at its deadline and logs only once for this car")
    local urgent = newRider("emergency")
    check(Vehicle.board(urgent, car, 1, { immediateSeat = true }), "fixture can use verified immediate entry")
    local audio = car.sounds
    check(Vehicle.exit(urgent, car, 1, { snapshot = { immediateCount = 1 } })
        and not urgent.vehicle and not Vehicle.seatAnimationPending(car) and car.sounds == audio,
        "an immediate threat skips the animation and verifies physical exit")
    local escalated = newRider("escalated")
    check(Vehicle.board(escalated, car, 1, { immediateSeat = true })
        and select(2, Vehicle.exit(escalated, car, 1)) == Vehicle.EXIT_ANIMATING,
        "an ordinary exit can be owned when danger appears")
    check(Vehicle.finishEmergencyExit(escalated, { closeThreatCount = 1 })
        and not escalated.vehicle and not escalated.vars.bExitingVehicle,
        "a new threat settles the previously pending exit immediately")
    local oldFlags = IsoFlagType
    IsoFlagType = { water = "native_water" }
    for _, hazard in ipairs({ "fire", "water", "medical" }) do
        local who = newRider(hazard)
        if hazard == "medical" then
            function who:getBodyDamage() return { getHealth = function() return 3 end } end
        else
            outside[hazard] = true
        end
        check(Vehicle.board(who, car, 1, { immediateSeat = true })
            and Vehicle.exit(who, car, 1) and not who.vehicle,
            "fire, a flooded tile, and critical medical injury each keep safe verified exit immediate")
        outside[hazard] = nil
    end
    IsoFlagType = oldFlags
    local driver = newRider("urgent-driver")
    check(Vehicle.boardDriver(driver, car, { immediateSeat = true }), "the emergency driver is physically in seat zero")
    local drive = assert(Supervisor.begin(driver, { owner = "drive", action = "drive_route",
        priority = Supervisor.Priority.TRAVEL }))
    local previousRelease = SC.Driving.releaseForEmergencyExit
    local calls = 0
    SC.Driving.releaseForEmergencyExit = function(who, exact)
        check(who == driver and exact == car and Supervisor.isCurrent(drive),
            "emergency exit requests teardown only for its exact current drive lease")
        calls = calls + 1
        return Supervisor.cancel(who, "fixture_driver_emergency", nil, true)
    end
    check(not Vehicle.exit(driver, car, 0) and calls == 0 and driver.vehicle == car,
        "ordinary exit never releases a current driving lease on its own")
    check(Vehicle.exit(driver, car, 0, { immediateExit = true }) and calls == 1
        and not driver.vehicle and not Supervisor.current(driver),
        "the parked emergency driver releases and physically exits in the same call")
    SC.Driving.releaseForEmergencyExit = previousRelease
    local moving = newRider("moving")
    check(Vehicle.board(moving, car, 1, { immediateSeat = true }), "moving fixture first takes the passenger seat")
    check(select(2, Vehicle.exit(moving, car, 1)) == Vehicle.EXIT_ANIMATING,
        "parked car starts a passenger exit")
    car.speed = 8
    Vehicle.tickSeatAnimations()
    check(moving.vehicle == car and not moving.vars.bExitingVehicle and car.animation[1] == "idle"
        and not Vehicle.seatAnimationPending(car), "a moving car cancels exit and retains exact occupancy")
    SC.Actor.isCompanion, SC.Registry.idOf = oldCompanion, oldId
    SC.Actor.stop, SC.Actor.recover, SC.Diagnostics.report = oldStop, oldRecover, oldReport
end

print("VEHICLE_KEY_RECOVERY_PASS checks=" .. tostring(checks))
