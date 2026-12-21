-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local native = SC.NativeHabitActions
local actor, player = {}, {}
local function container()
    local value = {}
    function value:contains(item)
        for _, entry in ipairs(self) do if entry == item then return true end end
        return false
    end
    function value:Remove(item)
        for index, entry in ipairs(self) do
            if entry == item then
                table.remove(self, index)
                item.container = nil
                return true
            end
        end
        return false
    end
    function value:AddItem(item)
        self[#self + 1], item.container = item, self
        return item
    end
    function value:getContainingItem() return self.bag end
    function value:getFreeCapacity() return self.free or 1 end
    return value
end
local inventory, bag = container(), container()
function actor:getInventory() return inventory end
local function item(kind, uses, source)
    local value = { kind = "Base." .. kind, uses = uses or 1 }
    function value:getFullType() return self.kind end
    function value:getContainer() return self.container end
    function value:getCurrentUses() return self.uses end
    function value:getCurrentUsesFloat() return self.uses * 0.05 end
    function value:getRequireInHandOrInventory() return { "Base.Lighter" } end
    function value:setJobDelta(progress) self.progress = progress end
    return (source or inventory):AddItem(value)
end
bag.bag = item("Schoolbag")
SC.Actor = { isCompanion = function(value) return value == actor end }
SC.GameplayUtil = { containerContainsIdentity = function(source, entry) return source:contains(entry) end }
SC.provideRole("verifiedTransfer", "WorkTransport")
SC.WorkTransport = { transferVerified = function(source, target, entry)
    return source:Remove(entry) and target:AddItem(entry) ~= nil
end }
local queue = { queue = {} }
function queue:removeFromQueue(entry)
    if self.queue[1] == entry then table.remove(self.queue, 1) end
end
function queue:onCompleted(entry)
    self:removeFromQueue(entry)
    self.current = self.queue[1]
end
ISTimedActionQueue = {
    getTimedActionQueue = function(value) assert(value == actor) return queue end,
    add = function(action)
        queue.current, queue.queue[1] = action, action
        action.action = {}
    end
}

local function check(value, reason) assert(value, reason) end
local originalFlame = function(value) assert(value == player) return "player flame" end
ISInventoryPaneContextMenu = { hasOpenFlame = originalFlame }
local constructorRaises = false
local consumed = 0
ISEatFoodAction = {
    new = function(_, character, cigarette)
        check(ISInventoryPaneContextMenu.hasOpenFlame(character) == false, "companion has no player-pane flame")
        check(ISInventoryPaneContextMenu.hasOpenFlame(player) == "player flame", "the player's flame is unmodified")
        if constructorRaises then error("fixture constructor rejection") end
        return { character = character, item = cigarette, carLighter = true,
            isValidStart = function() return true end,
            isValid = function(self) return inventory:contains(self.item) end,
            forceStop = function() end }
    end,
    start = function(self)
        check(self.carLighter == false, "use the chosen carried igniter")
        local igniter = self:getRequiredItem()
        igniter.uses = igniter.uses - 1
    end,
    complete = function(self)
        check(inventory:Remove(self.item), "stock effect consumes the exact tobacco")
        consumed = consumed + 1
        return true
    end,
}

local cigarette, lighter, other = item("CigaretteSingle", 1, bag), item("Lighter", 1, bag), item("Lighter", 10)
check(not SC_TEST_NATIVE_STARTERS.startSmoke(player, cigarette, lighter), "only a companion can use this action")
constructorRaises = true
check(not SC_TEST_NATIVE_STARTERS.startSmoke(actor, cigarette, lighter), "stock constructor rejection returns safely")
check(ISInventoryPaneContextMenu.hasOpenFlame == originalFlame and bag:contains(cigarette) and bag:contains(lighter),
    "the fire lookup and both exact item locations are restored after rejection")
constructorRaises = false
check(SC_TEST_NATIVE_STARTERS.startSmoke(actor, cigarette, lighter), "queue a real single while the last charge is available")
check(not SC_TEST_NATIVE_STARTERS.startSmoke(actor, cigarette, other), "an active cigarette cannot be restarted with a different igniter")
local action = queue.current
action:start()
check(native.smokeStatus(actor).lit and lighter.uses == 0 and other.uses == 10 and action:isValid(),
    "the selected last charge can finish the already lit cigarette")
check(action:complete() and action:complete(), "completion is idempotent")
queue:onCompleted(action)
local receipt = native.smokeStatus(actor)
check(not receipt.active and receipt.lit and receipt.consumed and consumed == 1 and bag:contains(lighter),
    "verified consumption is retained and the exact lighter is restored")

local rolled = item("CigaretteRolled", 1, bag)
check(SC_TEST_NATIVE_STARTERS.startSmoke(actor, rolled, other), "queue a rolled cigarette")
action = queue.current
local queued = {}
queue.queue[2] = queued
local cancelled, reason, interrupted = native.cancelSmoke(actor, "fixture_pre_light")
check(cancelled and reason == "fixture_pre_light" and not interrupted.lit and not interrupted.consumed
    and other.uses == 10 and bag:contains(rolled) and queue.current == queued,
    "before-light cancellation leaves both supplies intact and advances the unrelated queue")
queue:onCompleted(queued)
check(SC_TEST_NATIVE_STARTERS.startSmoke(actor, rolled, other), "start another rolled cigarette")
action = queue.current
action:start()
cancelled, reason, interrupted = native.cancelSmoke(actor, "fixture_post_light")
check(cancelled and reason == "fixture_post_light" and interrupted.lit and not interrupted.consumed
    and other.uses == 9 and consumed == 1 and not action:complete(),
    "after-light cancellation preserves the real ignition debit without calling native consumption")

local function recipeItem(kind)
    return { getFullName = function() return "Base." .. kind end, getWeight = function() return 0.01 end }
end
local recipeInput = {
    getPossibleInputItems = function() return { recipeItem("CigarettePack") } end,
    getIntAmount = function() return 1 end,
    isKeep = function() return false end, isDestroy = function() return false end,
}
local recipeOutput = {
    getPossibleResultItems = function() return { recipeItem("CigaretteSingle") } end,
    getIntAmount = function() return 1 end,
}
local recipe = { getInputs = function() return { recipeInput } end, getOutputs = function() return { recipeOutput } end,
    getIndexForIO = function(_, input) assert(input == recipeInput) return 0 end }
function getScriptManager()
    return { getCraftRecipe = function(_, name) assert(name == "TakeACigarette") return recipe end }
end
ArrayList = { new = function()
    return { add = function(self, entry) self[#self + 1] = entry end }
end }
local pack, untouched = item("CigarettePack", 1, bag), item("CigarettePack", 5)
HandcraftLogic = { new = function()
    local function noop() end
    return { setContainers = noop, setRecipe = noop, setTargetVariableInputRatio = noop, setManualSelectInputs = noop,
        clearManualInputs = noop, setManualInputsFor = function(_, input, values)
            return input == recipeInput and values[1] == pack
        end,
        canPerformCurrentRecipe = function() return true end }
end }
local extracted
ISHandcraftAction = { new = function(_, character, stockRecipe, _, _, _, manual)
    assert(character == actor and stockRecipe == recipe and manual[0][1] == pack)
    return { character = actor, manualInputs = manual,
        isValid = function() return true end, forceStop = function() end,
        logic = { getCreatedOutputItems = function(_, list) list:add(extracted) end },
        performRecipe = function()
            pack.uses = pack.uses - 1
            inventory:Remove(pack)
            extracted = item("CigaretteSingle")
        end }
end }
inventory.free = 0
check(not SC_TEST_NATIVE_STARTERS.startSmoke(actor, pack, other) and bag:contains(pack) and pack.uses == 1,
    "a full inventory rejects extraction without dropping the output")
inventory.free = nil
check(SC_TEST_NATIVE_STARTERS.startSmoke(actor, pack, other), "native one-cigarette recipe starts for the exact pack")
local extract = queue.current
check(extract:performRecipe() and extract:performRecipe() and pack.uses == 0 and untouched.uses == 5,
    "only one use of the exact selected pack is committed")
queue:onCompleted(extract)
check(native.smokeStatus(actor).active and queue.current.item == extracted,
    "the second phase uses only the exact recipe output")
action = queue.current
action:start()
check(action:complete(), "the extracted cigarette is consumed through the native eat action")
queue:onCompleted(action)
check(native.smokeStatus(actor).consumed and consumed == 2 and other.uses == 8,
    "pack and loose cigarettes yield one real ignition and consumption each")
print("native smoking action checks passed")
