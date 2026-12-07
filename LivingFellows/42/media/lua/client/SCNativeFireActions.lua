-- SPDX-License-Identifier: MIT

require "Camping/ISCampingMenu"
require "Camping/TimedActions/ISAddFuelAction"
require "Camping/TimedActions/ISLightFromKindle"
require "Camping/TimedActions/ISLightFromLiterature"
require "Camping/TimedActions/ISLightFromPetrol"
require "Camping/TimedActions/ISPutOutCampfireAction"
require "TimedActions/ISBBQAddFuel"
require "TimedActions/ISBBQLightFromKindle"
require "TimedActions/ISBBQLightFromLiterature"
require "TimedActions/ISBBQLightFromPetrol"
require "TimedActions/ISBBQExtinguish"
require "TimedActions/ISBBQToggle"
require "TimedActions/ISPutOutFire"

local SC = LivingFellows
SC.NativeFireActions = SC.NativeFireActions or {}
local Fire = SC.NativeFireActions
local records = setmetatable({}, { __mode = "k" })
local context

local operations = {
    build_campfire = { kind = "build" },
    fuel_campfire = { kind = "fuel", class = "ISAddFuelAction", campfire = true },
    light_campfire_kindling = { kind = "kindle", class = "ISLightFromKindle", campfire = true, lit = true },
    light_campfire_tinder = { kind = "tinder", class = "ISLightFromLiterature", campfire = true, lit = true },
    light_campfire_petrol = { kind = "petrol", class = "ISLightFromPetrol", campfire = true, lit = true },
    extinguish_campfire = { kind = "off", class = "ISPutOutCampfireAction", campfire = true, lit = false },
    fuel_bbq = { kind = "fuel", class = "ISBBQAddFuel" },
    light_bbq_kindling = { kind = "kindle", class = "ISBBQLightFromKindle", lit = true },
    light_bbq_tinder = { kind = "tinder", class = "ISBBQLightFromLiterature", lit = true },
    light_bbq_petrol = { kind = "petrol", class = "ISBBQLightFromPetrol", lit = true },
    extinguish_bbq = { kind = "off", class = "ISBBQExtinguish", lit = false },
    toggle_propane = { kind = "toggle", class = "ISBBQToggle" },
    suppress_fire = { kind = "suppress", class = "ISPutOutFire" },
}

local sticks = { WoodenStick = true, WoodenStick2 = true, TreeBranch = true, TreeBranch2 = true }

local function read(object, name, ...)
    local ok, value = context.invoke(object, name, ...)
    if ok then return value end
    return nil
end

local function itemType(item)
    return read(item, "getType")
end

local function tagged(item, name)
    return ItemTag and ItemTag[name] ~= nil and read(item, "hasTag", ItemTag[name]) == true
end

local function uses(item)
    return tonumber(read(item, "getCurrentUses"))
end

local function fluidAmount(item)
    return tonumber(read(read(item, "getFluidContainer"), "getAmount"))
end

local function loaded(record)
    return read(getCell(), "getGridSquare", record.x, record.y, record.z) == record.square
end

local function actorInReach(record)
    local square = read(record.actor, "getCurrentSquare")
    local x, y = tonumber(read(square, "getX")), tonumber(read(square, "getY"))
    if not x or not y or read(square, "getZ") ~= record.z then return false end
    local dx, dy = math.abs(record.x - x), math.abs(record.y - y)
    if record.operation.kind == "suppress" then
        return dx + dy == 1 and read(square, "getFire") == nil
            and read(square, "has", IsoFlagType.burning) == false
    end
    return dx <= 1 and dy <= 1 and dx + dy > 0
end

local function campfireOn(square)
    local system = CCampfireSystem and CCampfireSystem.instance
    local fire = read(system, "getLuaObjectOnSquare", square)
    local object = read(fire, "getIsoObject")
    if object and read(object, "getSquare") == square then return fire, object end
end

local function serverCampfire(record)
    local system = SCampfireSystem and SCampfireSystem.instance
    local fire = system and read(system, "getLuaObjectAt", record.x, record.y, record.z)
    local object = read(fire, "getIsoObject")
    if object and read(object, "getSquare") == record.square then return fire, object end
end

local function heat(record)
    if record.operation.campfire then
        local fire, object = campfireOn(record.square)
        if fire ~= record.spec.campfire or not object or object ~= record.spec.object then return nil end
        -- Server state is authoritative in single-player and changes before the
        -- matching client map object becomes visible to a UI/survey pulse.
        local authoritative, actual = serverCampfire(record)
        if not authoritative or actual ~= object then return nil end
        if type(authoritative.isLit) ~= "boolean" then return nil end
        return authoritative.isLit, tonumber(authoritative.fuelAmt)
    end
    local object = record.spec.object
    if read(object, "getSquare") ~= record.square or (tonumber(read(object, "getObjectIndex")) or -1) < 0 then
        return nil
    end
    local lit = read(object, "isLit")
    if type(lit) ~= "boolean" then return nil end
    return lit, tonumber(read(object, "getFuelAmount"))
end

local function exactTerrainFire(record)
    local square = record.square
    local fire = read(square, "getFire")
    return fire and fire == record.terrainFire and read(fire, "isPermanent") == false
        and read(square, "has", IsoFlagType.burning) == true
end

local function exactBuildStones(record)
    -- The stock builder removes by short type. Do not let an unrelated stack,
    -- including one added while the animation plays, change its selection.
    local items = read(record.inventory, "getItems")
    local count = tonumber(read(items, "size"))
    if not count then return false end
    local selected = 0
    for index = 0, count - 1 do
        local item = read(items, "get", index)
        if itemType(item) == "Stone2" then
            if not record.stoneSet[item] then return false end
            selected = selected + 1
            if selected == 3 then return true end
        end
    end
    return false
end

local function stockFuel(record, validator)
    local item = record.spec.item
    if not ISCampingMenu or not ISCampingMenu[validator](item) then return nil end
    local amount = tonumber(ISCampingMenu.getFuelDurationForItem(item))
    if not amount or amount <= 0 or amount ~= amount or amount == math.huge then return nil end
    -- Campfire fuel is fractional, while native IsoBarbecue.addFuel accepts
    -- integral minutes. Use the amount the stock Java method can apply.
    if not record.operation.campfire then amount = math.floor(amount) end
    if amount == 0 and record.operation.kind == "fuel" then return nil end
    return amount
end

local function suppliesValid(record)
    local spec, kind = record.spec, record.operation.kind
    if kind == "fuel" or kind == "tinder" then
        local validator = kind == "fuel" and "isValidFuel" or "isValidTinder"
        if stockFuel(record, validator) ~= record.fuelAmount then return false end
    end
    if kind == "tinder" or kind == "petrol" then
        local name = itemType(spec.lighter)
        if not (name == "Lighter" or name == "Matches" or tagged(spec.lighter, "START_FIRE"))
            or (uses(spec.lighter) or 0) < 1 then return false end
    end
    if kind == "petrol" then
        return ISCampingMenu and ISCampingMenu.isPetrol(spec.item) == true
    elseif kind == "kindle" then
        return itemType(spec.plank) == "PercedWood" and sticks[itemType(spec.stick)] == true
    elseif kind == "suppress" then
        return FireFighting and FireFighting.isExtinguisher(spec.item) == true
            and FireFighting.getExtinguisherUses(spec.item) == record.suppressionUses
    end
    return true
end

local function proof(record)
    return { action = record.spec.action, actionToken = record.timedAction, ownerToken = record.ownerToken,
        object = record.resultObject or record.spec.object,
        campfire = record.resultCampfire or record.spec.campfire, square = record.square,
        item = record.spec.item or record.spec.stick, lit = record.lit, fuel = record.fuel,
        amountUsed = record.amountUsed, verified = record.achieved == true,
        invoked = record.invoked == true, achieved = record.achieved == true,
        uncertain = record.uncertain == true }
end

local function valid(record)
    if record.cancelled or record.reason or records[record.actor] ~= record
        or read(record.actor, "isDead") ~= false
        or read(record.actor, "getVehicle") ~= nil or read(record.actor, "isOnFire") == true
        or not loaded(record) or not actorInReach(record) then return false end
    if record.ownerToken and SC.ActionSupervisor and SC.ActionSupervisor.isCurrent
        and not SC.ActionSupervisor.isCurrent(record.ownerToken) then return false end
    local okay, allowed, reason = pcall(record.spec.valid, record.timedAction)
    if not okay or allowed ~= true then
        record.reason = okay and reason or "camp_fire_context_changed"
        return false
    end
    for _, item in ipairs(record.items) do
        if not context.rootOwns(record, item) then return false end
    end
    local kind = record.operation.kind
    if kind == "suppress" then
        if not exactTerrainFire(record) then return false end
    elseif kind == "build" then
        if serverCampfire(record) or campfireOn(record.square) or read(record.square, "isOutside") ~= true
            or record.z ~= 0 or not record.building:isValid(record.square, false) then return false end
    else
        local lit, fuel = heat(record)
        if lit == nil or fuel == nil then return false end
        if kind == "toggle" then
            if read(record.spec.object, "isPropaneBBQ") ~= true or fuel <= 0 or lit == record.desiredLit then return false end
        elseif not record.operation.campfire and read(record.spec.object, "isPropaneBBQ") ~= false then
            return false
        end
        if kind == "fuel" or kind == "tinder" then
            if fuel + record.fuelAmount > getCampingFuelMax() then return false end
        end
        if record.operation.lit ~= nil and lit == record.operation.lit then return false end
        if (kind == "kindle" or kind == "petrol") and fuel <= 0 then return false end
        if kind == "tinder" and fuel + record.fuelAmount <= 0 then return false end
    end
    return suppliesValid(record)
end

local function spentOne(record, item, before)
    return before ~= nil and (context.consumed(record, item) and before == 1
        or context.rootOwns(record, item) and uses(item) == before - 1)
end

local function verify(record, beforeFuel, beforeAmount, beforeLighter)
    local kind, spec = record.operation.kind, record.spec
    if kind == "build" then
        for _, stone in ipairs(record.items) do
            if not context.consumed(record, stone) then return false end
        end
        local campfire, object = serverCampfire(record)
        if not campfire or not object then return false end
        local client, clientObject = campfireOn(record.square)
        record.resultCampfire = clientObject == object and client or nil
        record.resultObject, record.amountUsed = object, 3
        return true
    end
    if kind == "suppress" then
        if read(record.square, "getFire") ~= nil or read(record.square, "has", IsoFlagType.burning) ~= false then
            return false
        end
        local unit = record.suppressionUses
        if record.waterSuppression then
            local after = fluidAmount(spec.item)
            if after == nil then after = tonumber(FireFighting.getWaterUsesInteger(spec.item)) end
            record.amountUsed = after ~= nil and beforeAmount - after or nil
            return after ~= nil and math.abs(record.amountUsed - unit * record.suppressionUnit) < 0.001
        end
        if spentOne(record, spec.item, beforeAmount) then record.amountUsed = 1; return true end
        return false
    end
    local lit, fuel = heat(record)
    record.lit, record.fuel = lit, fuel
    if lit == nil or fuel == nil then return false end
    if kind == "toggle" then return lit == record.desiredLit end
    if kind == "off" then return lit == false end
    if kind == "fuel" then
        local spent = record.drainableFuel and spentOne(record, spec.item, beforeAmount)
            or not record.drainableFuel and context.consumed(record, spec.item)
        if spent then record.amountUsed = 1 end
        return spent and math.abs(fuel - beforeFuel - record.fuelAmount) < 0.01
    end
    if kind == "tinder" then
        local spent = context.consumed(record, spec.item) and spentOne(record, spec.lighter, beforeLighter)
        if spent then record.amountUsed = 1 end
        return lit and spent and math.abs(fuel - beforeFuel - record.fuelAmount) < 0.01
    end
    if kind == "petrol" then
        local after = fluidAmount(spec.item)
        local required = ZomboidGlobals.LightFromPetrolAmount
        record.amountUsed = after ~= nil and beforeAmount - after or nil
        return lit and record.amountUsed ~= nil and math.abs(record.amountUsed - required) < 0.001
            and spentOne(record, spec.lighter, beforeLighter)
    end
    return false
end

local function stockBuild(record, action)
    local building = record.building
    -- The placement screen's perform also accesses drag state and can damage
    -- the primary tool. Apply the stock campfire placement at the commit.
    building:create(action.x, action.y, action.z, action.north, action.spriteName)
    record.square:RecalcAllWithNeighbours(true)
    buildUtil.setHaveConstruction(record.square, true)
    return true
end

local function prepareAction(record)
    local spec, operation = record.spec, record.operation
    local kind = operation.kind
    if kind == "build" then
        record.building = campingCampfire:new(record.actor)
        record.building.player = read(record.actor, "getPlayerNum")
        local duration = 200 - (tonumber(read(record.actor, "getPerkLevel", Perks.Woodwork)) or 0) * 5
        local action = ISBuildAction:new(record.actor, record.building, record.x, record.y, record.z,
            false, record.building:getSprite(), duration)
        if read(record.actor, "isTimedActionInstant") == true then action.maxTime = 1 end
        action.stopOnWalk, action.stopOnRun = true, true
        return action
    end
    local class = _G[operation.class]
    if not class or type(class.new) ~= "function" then return nil end
    local target = operation.campfire and spec.campfire or spec.object
    if kind == "fuel" then
        return class:new(record.actor, target, spec.item, record.fuelAmount)
    elseif kind == "kindle" then
        return class:new(record.actor, spec.plank, spec.stick, target)
    elseif kind == "tinder" then
        local action = class:new(record.actor, spec.item, spec.lighter, target, record.fuelAmount)
        action.fuelAmt = record.fuelAmount
        return action
    elseif kind == "petrol" then
        return class:new(record.actor, target, spec.lighter, spec.item, 20)
    elseif kind == "suppress" then
        return class:new(record.actor, { record.square }, spec.item, record.suppressionUses)
    end
    return class:new(record.actor, target)
end

local function cleanupPresentation(record, action)
    for _, item in ipairs(record.items) do context.invoke(item, "setJobDelta", 0) end
    if action.sound then context.invoke(record.actor, "stopOrTriggerSound", action.sound) end
    if record.operation.kind == "kindle" and type(action.stopSound) == "function" then
        pcall(action.stopSound, action)
    end
    if record.operation.kind == "build" then
        record.building.ghostSprite = nil
        if action.craftingSound and action.craftingSound ~= 0 then
            context.invoke(read(record.actor, "getEmitter"), "stopSound", action.craftingSound)
        end
    end
    context.invoke(record.inventory, "setDrawDirty", true)
end

local function resolveEffect(record, action, effect)
    if record.attempted then return record.achieved == true end
    record.attempted = true
    local verified, result
    local function guarded()
        if record.guardInvoked then return false, "camp_fire_commit_repeated", proof(record) end
        record.guardInvoked = true
        verified, result = effect()
        local receipt = proof(record)
        receipt.verified, receipt.achieved = verified == true, verified == true
        return verified, result, receipt
    end
    local okay, accepted, reason = pcall(record.spec.commit, guarded, action)
    record.achieved = okay and accepted == true and verified == true
    if record.invoked and (verified == nil or verified == true and not record.achieved) then
        record.uncertain = true
    end
    record.reason = record.achieved and "camp_fire_action_verified"
        or result and result ~= "camp_fire_action_verified" and result
        or okay and reason or "camp_fire_commit_rejected"
    return record.achieved
end

local function complete(record, action, stockEffect)
    if record.attempted then return record.achieved == true end
    if not record.started or not context.tracked(record.actor, record) or not action:isValid() then
        record.reason = record.reason or "camp_fire_context_changed"
        return false
    end
    return resolveEffect(record, action, function()
        if not context.tracked(record.actor, record) or not action:isValid() then
            return false, "camp_fire_context_changed"
        end
        local kind, spec = record.operation.kind, record.spec
        if kind == "build" and not exactBuildStones(record) then return false, "camp_fire_stones_changed" end
        local _, fuel = heat(record)
        local amount
        if kind == "petrol" then amount = fluidAmount(spec.item)
        elseif kind == "suppress" and record.waterSuppression then
            amount = fluidAmount(spec.item) or tonumber(FireFighting.getWaterUsesInteger(spec.item))
        else amount = uses(spec.item) end
        local lighter = uses(spec.lighter)
        if (kind == "petrol" or kind == "suppress") and amount == nil then
            return false, "camp_fire_supply_unreadable"
        end
        record.invoked = true
        local called, native = pcall(stockEffect, action)
        if not called or native ~= true or not verify(record, fuel, amount, lighter) then
            record.uncertain = true
            return false, "camp_fire_effect_unverified"
        end
        return true, "camp_fire_action_verified"
    end)
end

local function wrap(record, action)
    local kind = record.operation.kind
    local stockValid, stockStart, stockUpdate, stockComplete = action.isValid, action.start, action.update, action.complete
    action.isValid = function(self)
        if record.achieved then return true end
        if not valid(record) then return false end
        local okay, result = pcall(stockValid, self)
        return okay and result == true
    end
    action.start = function(self)
        if record.started or not self:isValid() then return end
        local okay
        if kind == "build" then
            -- Use stock build presentation without starting a player placement
            -- transaction. The stock builder runs at verified completion.
            self.craftingSound, self.soundTime = 0, 0
            okay = pcall(self.item.onTimedActionStart, self.item, self)
        else
            okay = pcall(stockStart, self)
        end
        record.started = okay
        if not okay then record.reason = "camp_fire_start_failed" end
    end
    action.update = function(self)
        if record.achieved or not record.started then return end
        if kind == "kindle" then
            if not self:isValid() or not context.tracked(record.actor, record) then return end
            -- Vanilla kindling rolls and applies the result in update. Check
            -- ownership before this one native pulse, then receipt its exact
            -- effect in the same call. Do not run vanilla's automatic retry.
            local called = pcall(stockUpdate, self)
            local lit, fuel = heat(record)
            local broken = context.consumed(record, record.spec.stick)
            if not called or lit == nil then
                record.uncertain = true
                record.reason = "camp_fire_kindling_unverified"
                self:forceStop()
            elseif lit == true or broken then
                record.invoked, record.lit, record.fuel = true, lit, fuel
                record.amountUsed = broken and 1 or 0
                resolveEffect(record, self, function()
                    if lit and not broken then return true, "camp_fire_action_verified" end
                    return false, "camp_fire_kindling_broke"
                end)
                self:forceComplete()
            end
        elseif kind == "suppress" then
            self.character:faceLocationF(record.x + 0.5, record.y + 0.5)
        else
            stockUpdate(self)
        end
    end
    action.complete = function(self)
        if kind == "kindle" then
            if not record.attempted then record.reason = record.reason or "camp_fire_kindling_unlit" end
            return record.achieved == true
        elseif kind == "build" then
            return complete(record, self, function() return stockBuild(record, self) end)
        end
        return complete(record, self, stockComplete)
    end
    action.stop = function(self)
        record.cancelled = true
        record.reason = record.reason or "camp_fire_action_interrupted"
        cleanupPresentation(record, self)
        context.stopQueue(record, self)
    end
    action.perform = function(self)
        cleanupPresentation(record, self)
        if not pcall(ISBaseTimedAction.perform, self) then context.stopQueue(record, self) end
    end
end

local function collectSupplies(record)
    local spec, kind = record.spec, record.operation.kind
    if kind == "build" then
        if type(spec.stones) ~= "table" or #spec.stones ~= 3 then return false end
        record.stoneSet = {}
        for _, stone in ipairs(spec.stones) do
            if read(stone, "getFullType") ~= "Base.Stone2" or record.stoneSet[stone] then return false end
            record.stoneSet[stone] = true
            record.items[#record.items + 1] = stone
        end
    elseif kind == "fuel" or kind == "tinder" or kind == "petrol" or kind == "suppress" then
        if not spec.item then return false end
        record.items[1] = spec.item
        if kind == "tinder" or kind == "petrol" then
            if not spec.lighter or spec.lighter == spec.item then return false end
            record.items[2] = spec.lighter
        end
    elseif kind == "kindle" then
        if not spec.plank or not spec.stick or spec.plank == spec.stick then return false end
        record.items[1], record.items[2] = spec.plank, spec.stick
    end
    if kind == "fuel" or kind == "tinder" then
        local validator = kind == "fuel" and "isValidFuel" or "isValidTinder"
        record.fuelAmount = stockFuel(record, validator)
        if record.fuelAmount == nil then return false end
        record.drainableFuel = read(spec.item, "IsDrainable") == true
            and not tagged(spec.item, "IS_FIRE_FUEL_SINGLE_USE")
    elseif kind == "suppress" then
        if not FireFighting or not FireFighting.isExtinguisher(spec.item) then return false end
        record.suppressionUses = FireFighting.getExtinguisherUses(spec.item)
        record.waterSuppression = read(spec.item, "isWaterSource") == true
        record.suppressionUnit = fluidAmount(spec.item) ~= nil
            and ZomboidGlobals.fireFightingFluidContainerMillilitresPerUse / 1000 or 1
        record.terrainFire = read(record.square, "getFire")
    elseif kind == "toggle" then
        if type(spec.desiredLit) ~= "boolean" then return false end
        record.desiredLit = spec.desiredLit
    end
    return suppliesValid(record)
end

local function release(record)
    if record.cleaned then return true end
    if not context.restore(record) then return false end
    record.cleaned = true
    return true
end

local function start(actor, spec)
    local operation = type(spec) == "table" and operations[spec.action]
    if not actor or not operation or not spec.square or type(spec.valid) ~= "function"
        or type(spec.commit) ~= "function" then return false, "camp_fire_intent_invalid" end
    if (type(isClient) == "function" and isClient()) or (type(isServer) == "function" and isServer()) then
        return false, "camp_fire_singleplayer_required"
    end
    if read(actor, "isLocalPlayer") ~= false or read(actor, "isDead") ~= false
        or read(actor, "getVehicle") ~= nil then return false, "camp_fire_companion_required" end
    local prior = records[actor]
    if prior and not prior.cleaned or context.activity(actor) ~= "none"
        or read(actor, "isAttackStarted") == true then return false, "camp_fire_actor_busy" end
    local standing, standReason = context.leaveSeating(actor)
    if standing ~= true then return false, standReason end
    local exact = {}
    for key, value in pairs(spec) do exact[key] = value end
    local record = { actor = actor, spec = exact, square = spec.square, operation = operation,
        kind = "camp_fire_action", ownerToken = spec.token, startedAt = context.now(),
        inventory = read(actor, "getInventory"), items = {}, staged = {},
        x = tonumber(read(spec.square, "getX")), y = tonumber(read(spec.square, "getY")),
        z = tonumber(read(spec.square, "getZ")) }
    if not record.inventory or record.x == nil or record.y == nil or record.z == nil
        or not loaded(record) or not actorInReach(record) then return false, "camp_fire_stand_unavailable" end
    local gathered, supplied = pcall(collectSupplies, record)
    if not gathered or not supplied then return false, "camp_fire_supply_invalid" end
    local constructed, action = pcall(prepareAction, record)
    if not constructed or not action then return false, "camp_fire_native_unavailable" end
    record.timedAction = action
    wrap(record, action)
    records[actor] = record
    local staged = true
    for _, item in ipairs(record.items) do
        if not context.stage(record, item) then staged = false; break end
    end
    if staged and operation.kind == "build" then staged = exactBuildStones(record) end
    local accepted, reason
    if staged then accepted, reason = context.enqueue(record, action) end
    if accepted then return true, "camp_fire_action_started", action end
    record.cancelled, record.reason = true, record.reason or reason or "camp_fire_stage_failed"
    if context.tracked(actor, record) or not release(record) or record.started then
        return false, record.reason, action
    end
    records[actor] = nil
    return false, record.reason
end

local function status(actor, handle)
    local record = actor and records[actor]
    if not record or handle and record.timedAction ~= handle then return "none" end
    if context.tracked(actor, record) then
        -- Kindling can legitimately outlast the default animation stall budget.
        -- Extend it only when the native queue has made observable progress.
        local supervisor = record.ownerToken and SC.ActionSupervisor
        if record.started and supervisor and supervisor.progress and not record.attempted then
            local delta = tonumber(read(record.timedAction, "getJobDelta"))
            if delta and delta >= 0 and delta <= 1 then
                local step = math.floor(delta * 20)
                if step > (record.progressStep or -1) then
                    record.progressStep = step
                    supervisor.progress(record.ownerToken, "camp_fire:" .. tostring(step), { progress = delta })
                end
            end
        end
        return "active", record.reason, proof(record)
    end
    if not release(record) then return "active", "camp_fire_inventory_pending", proof(record) end
    return record.achieved and "completed" or "failed",
        record.reason or "camp_fire_action_interrupted", proof(record)
end

local function cancel(actor, handle, reason)
    local record = actor and records[actor]
    if not record or handle and record.timedAction ~= handle then return true, "camp_fire_no_longer_owned" end
    record.cancelled = true
    record.reason = record.reason or reason or "camp_fire_action_cancelled"
    if context.tracked(actor, record) then
        context.stopQueue(record, record.timedAction)
        if context.tracked(actor, record) then return false, "camp_fire_cancel_pending" end
        cleanupPresentation(record, record.timedAction)
    end
    if not release(record) then return false, "camp_fire_inventory_pending" end
    if reason == "runtime_reset" or reason == "actor_released" then records[actor] = nil end
    return true, record.reason, proof(record)
end

function Fire.configure(actions, dependencies)
    context = dependencies
    actions.startCampFireAction = start
    actions.campFireActionStatus = status
    actions.cancelCampFireAction = cancel
end

function Fire.activity(actor)
    local record = records[actor]
    if not record or record.cleaned then return "none" end
    return context.tracked(actor, record) and "active" or "result_pending",
        "camp_fire_action", record.spec.action, record.startedAt, record
end

function Fire.reset(actor, reason)
    if actor then
        cancel(actor, nil, reason)
        if reason == "actor_released" then records[actor] = nil end
    else
        for owner in pairs(records) do cancel(owner, nil, reason) end
    end
end

return Fire
