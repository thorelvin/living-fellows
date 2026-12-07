-- SPDX-License-Identifier: MIT
-- Installed Build 42 stock fire actions, with deterministic native state seams.
local SC = LivingFellows
local f, native = SC.TestFixture, SC.NativeActions
local checks = 0
local function check(value, reason)
    checks = checks + 1
    assert(value, "native fire action " .. checks .. ": " .. reason)
end

local function list(values)
    return {
        size = function() return #values end,
        get = function(_, index) return values[index + 1] end,
    }
end

function convertToPZNetTable(value) return value end
function getPlayerInventory() error("companion opened the player inventory pane") end
function getPlayerHotbar() error("companion opened the player hotbar") end
function sendRemoveItemFromContainer() end
function getCampingFuelMax() return 500 end
function getGameTime() return { getMultiplier = function() return 1 end } end
function ZombRand() return 0 end
CharacterStat = { ENDURANCE = "endurance" }
ComponentType = { FluidContainer = "fluid" }
ItemTag = { START_FIRE = "start_fire", IS_FIRE_FUEL_SINGLE_USE = "single_use" }
IsoFlagType.burning = "burning"
ZomboidGlobals = { fireFightingFluidContainerMillilitresPerUse = 100 }
Metabolics = { HeavyDomestic = "heavy_domestic" }
campingText = { addFuel = "add fuel", lightCampfire = "light campfire" }
ISCampingMenu = {
    isValidFuel = function(item) return item and item.fuel ~= nil end,
    getFuelDurationForItem = function(item) return item.fuel end,
}
function ISBaseTimedAction:getJobDelta() return self.testDelta or 0 end
function ISBaseTimedAction:forceComplete() self.forceCompleted = true end

local actor = f.actor("fire-worker", 4, 4, {})
actor.characterActions = {}
function actor.characterActions:add(action) self[#self + 1] = action end
function actor.characterActions:contains(action)
    for _, entry in ipairs(self) do if entry == action then return true end end
    return false
end
function actor.characterActions:remove(action)
    for index, entry in ipairs(self) do
        if entry == action then table.remove(self, index); return end
    end
end
function actor.characterActions:isEmpty() return #self == 0 end
function actor:getCharacterActions() return self.characterActions end
function actor:isLocalPlayer() return self.localPlayer == true end
function actor:isTimedActionInstant() return false end
function actor:reportEvent(event) self.lastFireEvent = event end
function actor:SetVariable(key, value) self.nativeVariable = {key, value} end
function actor:faceLocationF(x, y) self.faceX, self.faceY = x, y end
function actor:faceThisObject(object) self.fireTarget = object end
function actor:playSound() return 1 end
function actor:stopOrTriggerSound() end
function actor:getEmitter() return { stopOrTriggerSoundByName = function() end } end
function actor:getStats() return { remove = function() self.enduranceUsed = true end } end
function actor:getJoypadBind() return -1 end
function actor:setMetabolicTarget(value) self.metabolic = value end
function actor:removeFromHands(item)
    if self:getPrimaryHandItem() == item then self:setPrimaryHandItem(nil) end
    if self:getSecondaryHandItem() == item then self:setSecondaryHandItem(nil) end
end

local square = f.cell:getGridSquare(5, 4, 0)
local stand = actor:getCurrentSquare()
local nearby = f.cell:getGridSquare(5, 5, 0)
local function testSquare(target)
    function target:getFire() return self.fire end
    function target:has(flag) return flag == IsoFlagType.burning and self.fire ~= nil end
    function target:getMovingObjects() return list({}) end
    function target:stopFire() self.fire, self.stops = nil, (self.stops or 0) + 1 end
end
testSquare(square)
testSquare(stand)
testSquare(nearby)
local function terrainFire()
    return { isPermanent = function() return false end }
end

local root, bag = actor:getInventory(), f.inventory({})
local function add(name, storage, options)
    local item = f.item(name, "Item", options or {})
    function item:setJobType(job) self.job = job end
    function item:setJobDelta(delta) self.delta = delta end
    function item:hasComponent() return false end
    function item:isWaterSource() return false end
    function item:IsDrainable() return self.drainable == true end
    function item:getCurrentUses() return self.uses end
    function item:UseAndSync()
        self.uses = self.uses - 1
        if self.uses == 0 then self:getContainer():Remove(self) end
    end
    storage:AddItem(item)
    return item
end
local pack = add("Base.Bag_Schoolbag", root, { nestedInventory = bag })
function bag:getContainingItem() return pack end
function root:setDrawDirty(flag) self.drawDirty = flag end
local extinguisher = add("Base.Extinguisher", bag, { uses = 4, drainable = true, __class = "DrainableComboItem" })

local object = { square = square }
function object:getSquare() return self.square end
local server = { object = object, fuelAmt = 20, isLit = false }
function server:getIsoObject() return self.object end
function server:addFuel(amount) self.fuelAmt = self.fuelAmt + amount end
function server:lightFire() self.isLit = true end
function server:putOut() self.isLit = false end
local client = { x = 5, y = 4, z = 0, object = object, fuelAmt = 20, isLit = false }
function client:getIsoObject() return self.object end
function client:getObject() return self.object end
function client:getSquare() return square end
function client:updateFromIsoObject() self.fuelAmt, self.isLit = server.fuelAmt, server.isLit end
CCampfireSystem = { instance = { getLuaObjectOnSquare = function(_, tile) if tile == square then return client end end } }
SCampfireSystem = { instance = { getLuaObjectAt = function() return server end } }

local allowed, commits, duplicate = true, 0, false
local function intent(action, values)
    values = values or {}
    values.action, values.square = action, square
    values.valid = function() return allowed, "fixture_context_changed" end
    values.commit = function(effect)
        commits = commits + 1
        local result, reason, proof = effect()
        if duplicate then check(effect() == false, "same callback cannot apply the world effect twice") end
        return result, reason, proof
    end
    return values
end
local queue = ISTimedActionQueue.getTimedActionQueue(actor)
local function start(action, spec)
    local okay, reason, handle = native.startCampFireAction(actor, intent(action, spec))
    check(okay and handle and queue.current == handle, "stock action acquired: " .. tostring(reason))
    return handle
end
local function finish(handle, expected)
    local result = handle:complete()
    handle:perform()
    local phase, reason, receipt = native.campFireActionStatus(actor, handle)
    check(phase == expected and result == (expected == "completed") and receipt.achieved == result,
        "stock result verified: " .. tostring(reason))
    return receipt
end

square.fire, nearby.fire = terrainFire(), terrainFire()
local handle = start("suppress_fire", { item = extinguisher })
check(handle.Type == "ISPutOutFire" and #handle.squares == 1 and handle.squares[1] == square
    and extinguisher:getContainer() == root and handle.maxTime == 50,
    "exact singleton native suppression temporarily stages the carried item")
handle:update()
check(actor.faceX == 5.5 and actor.faceY == 4.5, "companion faces the actual burning tile")
duplicate = true
local receipt = finish(handle, "completed")
duplicate = false
check(square.fire == nil and nearby.fire and square.stops == 1 and receipt.amountUsed == 1
    and extinguisher.uses == 3 and extinguisher:getContainer() == bag and commits == 1,
    "one stock supply use, one target extinguished, neighboring fire untouched, original bag restored")

square.fire = terrainFire()
handle = start("suppress_fire", { item = extinguisher })
local differentFire = terrainFire()
square.fire = differentFire
receipt = finish(handle, "failed")
check(square.fire == differentFire and extinguisher.uses == 3 and not receipt.invoked
    and extinguisher:getContainer() == bag and commits == 1,
    "replacement fire is left alone without spending the staged item")

handle = start("suppress_fire", { item = extinguisher })
allowed = false
receipt = finish(handle, "failed")
allowed = true
check(square.fire == differentFire and extinguisher.uses == 3 and not receipt.invoked,
    "a newly protected or unreachable tile cannot consume a dose")
square.fire = nil

-- The stock action can put a fire out without the dose registering, for
-- example when another mod patches it. That result is not proven: hold it as
-- uncertain and never report it as a verified suppression.
square.fire = terrainFire()
local stockUse = extinguisher.UseAndSync
function extinguisher:UseAndSync() end
handle = start("suppress_fire", { item = extinguisher })
receipt = finish(handle, "failed")
extinguisher.UseAndSync = stockUse
check(square.fire == nil and extinguisher.uses == 3 and receipt.invoked and receipt.uncertain
        and not receipt.achieved and receipt.verified == false,
    "a suppression that spends no dose is held as uncertain, never verified")
square.fire = nil

local fuel = add("Base.Plank", root, { fuel = 15 })
handle = start("fuel_campfire", { object = object, campfire = client, item = fuel, fuelAmt = 15 })
check(handle.Type == "ISAddFuelAction" and actor.lastFireEvent == "EventLootItem",
    "native fuel action uses its presentation")
receipt = finish(handle, "completed")
check(server.fuelAmt == 35 and fuel:getContainer() == nil and receipt.fuel == 35,
    "exact native fixture and fuel item accounted for")

local plank = add("Base.PercedWood", root)
local stick = add("Base.WoodenStick2", root)
local originalSupervisor, owner, progress = SC.ActionSupervisor, {}, {}
SC.ActionSupervisor = {
    isCurrent = function(token) return token == owner end,
    progress = function(token, signature)
        check(token == owner, "native progress reports to the exact owner")
        progress[#progress + 1] = signature
    end,
}
handle = start("light_campfire_kindling",
    { object = object, campfire = client, plank = plank, stick = stick, token = owner })
handle.testDelta = 0.1
handle:update()
check(server.isLit == false and actor.enduranceUsed, "stock kindling consumes effort before its first roll")
native.campFireActionStatus(actor, handle)
native.campFireActionStatus(actor, handle)
handle.testDelta = 0.15
native.campFireActionStatus(actor, handle)
handle.testDelta = 0.12
native.campFireActionStatus(actor, handle)
check(#progress == 2, "long kindling gets a stall heartbeat only for advancing stock progress")
handle.testDelta = 0.4
handle:update()
receipt = finish(handle, "completed")
SC.ActionSupervisor = originalSupervisor
check(server.isLit == true and receipt.amountUsed == 0 and stick:getContainer() == root
    and queue.current == nil, "stock kindling lights exactly once in update without enqueuing a retry")

handle = start("extinguish_campfire", { object = object, campfire = client })
receipt = finish(handle, "completed")
check(server.isLit == false and receipt.lit == false, "native campfire shutdown proved against the server")

local contested = add("Base.Log", root, { fuel = 64 })
handle = start("fuel_campfire", { object = object, campfire = client, item = contested, fuelAmt = 64 })
local old = server
server = { object = { square = square }, getIsoObject = old.getIsoObject, fuelAmt = old.fuelAmt }
function server.object:getSquare() return self.square end
receipt = finish(handle, "failed")
check(contested:getContainer() == root and old.fuelAmt == 35 and not receipt.invoked,
    "stale server fixture blocks source consumption even with the same client location")



local water = add("Base.WaterBottled", root)
local reservoir = { amount = 1.5 }
function reservoir:getPrimaryFluid()
    return self.amount > 0 and { getFluidTypeString = function() return "TaintedWater" end } or nil
end
function reservoir:getAmount() return self.amount end
function reservoir:adjustAmount(amount) self.amount = amount end
function water:hasComponent(component) return component == ComponentType.FluidContainer end
function water:isWaterSource() return true end
function water:getFluidContainer() return reservoir end
square.fire = terrainFire()
handle = start("suppress_fire", { item = water })
receipt = finish(handle, "completed")
check(math.abs(reservoir.amount - 0.5) < 0.001 and math.abs(receipt.amountUsed - 1) < 0.001
    and water:getContainer() == root and square.fire == nil and nearby.fire,
    "stock water suppression spends one liter and keeps the exact container")

-- Model the native builder's first three root inventory matches. Its full
-- timed placement and server/client map visibility are exercised in-game.
ISBuildAction = ISBaseTimedAction:derive("ISBuildAction")
function ISBuildAction:new(character, building, x, y, z, north, sprite, time)
    local action = ISBaseTimedAction.new(self, character)
    action.item, action.x, action.y, action.z = building, x, y, z
    action.north, action.spriteName, action.maxTime = north, sprite, time
    return action
end
function ISBuildAction:isValid() return true end
buildUtil = { setHaveConstruction = function(target) target.haveConstruction = true end }
function square:isOutside() return true end
function square:RecalcAllWithNeighbours() end
function root:getItems() return list(self.items) end
local serverPending
campingCampfire = {}
function campingCampfire:new(character)
    return {
        getSprite = function() return "camping_01_6" end,
        isValid = function() return true end,
        onTimedActionStart = function() end,
        create = function()
            local spent = {}
            for _, item in ipairs(root.items) do
                if item:getType() == "Stone2" then
                    spent[#spent + 1] = item
                    if #spent == 3 then break end
                end
            end
            for _, item in ipairs(spent) do root:Remove(item) end
            serverPending = { getIsoObject = function() return object end }
        end,
    }
end
server, client = nil, nil
SCampfireSystem.instance.getLuaObjectAt = function() return serverPending end
local stones = { add("Base.Stone2", root), add("Base.Stone2", root), add("Base.Stone2", root) }
handle = start("build_campfire", { stones = stones })
local outsider = add("Base.Stone2", root)
table.remove(root.items, #root.items)
table.insert(root.items, 1, outsider)
receipt = finish(handle, "failed")
check(not receipt.invoked and not serverPending and outsider:getContainer() == root and stones[1]:getContainer() == root,
    "an unrelated earlier stock match cannot be consumed during commit")
root:Remove(outsider)

handle = start("build_campfire", { stones = stones })
local surplus = add("Base.Stone2", root)
receipt = finish(handle, "completed")
check(receipt.object == object and receipt.campfire == nil and receipt.amountUsed == 3
    and surplus:getContainer() == root and square.haveConstruction
    and stones[1]:getContainer() == nil and stones[2]:getContainer() == nil and stones[3]:getContainer() == nil,
    "the stock build consumes its three eligible stones even before the client entry exists")

print("NATIVE_FIRE_ACTIONS_PASS checks=" .. checks)
