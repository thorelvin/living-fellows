-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local SC = LivingFellows

local function makeFluid(initial)
    local fluid = { values = {} }
    for kind, amount in pairs(initial or {}) do fluid.values[kind] = amount end
    function fluid:getAmount()
        local total = 0
        for _, amount in pairs(self.values) do total = total + amount end
        return total
    end
    function fluid:isMixture()
        local count = 0
        for _ in pairs(self.values) do count = count + 1 end
        return count > 1
    end
    function fluid:createFluidSample()
        local entries = {}
        local total = self:getAmount()
        for kind, amount in pairs(self.values) do
            entries[#entries + 1] = { kind = kind, amount = amount }
        end
        table.sort(entries, function(a, b) return a.kind < b.kind end)
        return {
            size = function() return #entries end,
            getFluid = function(_, index)
                local entry = entries[index + 1]
                return entry and {
                    key = entry.kind,
                    getFluidTypeString = function() return entry.kind end,
                } or nil
            end,
            getPercentage = function(_, index)
                local entry = entries[index + 1]
                return entry and entry.amount / total or 0
            end,
            release = function() fluid.sampleReleased = true end,
        }
    end
    function fluid:getSpecificFluidAmount(kind)
        return self.values[kind.key] or 0
    end
    function fluid:getPrimaryFluid()
        local kind
        for candidate in pairs(self.values) do kind = candidate break end
        return kind and { getFluidTypeString = function() return kind end } or nil
    end
    function fluid:Empty() self.values = {} end
    function fluid:addFluid(kind, amount)
        self.values[kind] = (self.values[kind] or 0) + amount
    end
    return fluid
end

local nativeItemSerial = 1000000
local function makeItem(itemType, options)
    local item = options or {}
    nativeItemSerial = nativeItemSerial + 1
    item.nativeId = item.nativeId or nativeItemSerial
    item.itemType = itemType
    item.modData = item.modData or {}
    item.condition = item.condition or 10
    function item:getFullType() return self.itemType end
    function item:getType() return string.gsub(self.itemType, "Base%.", "") end
    function item:getDisplayName() return self.customTitle or self.itemType end
    function item:getName()
        local title = self:getDisplayName()
        if self.itemType == "Base.Rabbitmeat" then return title .. " (Fresh, Uncooked)" end
        return title
    end
    function item:setName(value) self.customTitle = value end
    function item:isCustomName() return self.customNameFlag == true end
    function item:setCustomName(value)
        self.customNameFlag = value
        if self.itemType == "Base.Rabbitmeat" then self.modData.customName = self:getDisplayName() end
    end
    if itemType == "Base.Notebook" then
        item.pages = item.pages or {}
        function item:isEmptyPages()
            for _, content in pairs(self.pages) do if content ~= "" then return false end end
            return true
        end
        function item:seePage(number) return self.pages[number] end
        function item:addPage(number, content) self.pages[number] = content end
        function item:getLockedBy() return self.lockedBy end
        function item:setLockedBy(value) self.lockedBy = value end
        function item:getCustomPages()
            return {
                size = function() local count = 0; for _ in pairs(self.pages) do count = count + 1 end; return count end,
                clear = function() self.pages = {} end,
                keySet = function()
                    local keys = {}; for number in pairs(self.pages) do keys[#keys + 1] = number end
                    table.sort(keys)
                    return { size = function() return #keys end,
                        get = function(_, index) return keys[index + 1] end }
                end,
            }
        end
    end
    function item:getCategory() return self.category or "Item" end
    function item:getDisplayCategory() return self.displayCategory or self:getCategory() end
    function item:getCondition() return self.condition end
    function item:getConditionMax() return self.conditionMax or 10 end
    function item:setCondition(value) self.condition = value end
    function item:getModData() return self.modData end
    function item:getID() return self.nativeId end
    function item:setID(value) self.nativeId = value end
    function item:getContainer() return self.container end
    function item:isFavorite() return self.favorite == true end
    function item:setFavorite(value) self.favorite = value == true end
    function item:getUses() return self.uses end
    function item:setUses(value) self.uses = value end
    -- Mirror the Build 42 bytecode contract. InventoryItem's base methods are
    -- not inverses, Food reports a hunger-derived value, and only drainables
    -- own a matching fractional-use pair.
    function item:getCurrentUsesFloat()
        if self.__class == "DrainableComboItem" then return self.currentUsesFloat end
        if self.__class == "Food" then return math.abs(self.hungerChange or 0) end
        return self.uses or 1
    end
    function item:setCurrentUsesFloat(value)
        if self.__class == "DrainableComboItem" then
            self.currentUsesFloat = value
        else
            self.uses = math.floor(value / (self.useDelta or 0.03125) + 0.5)
        end
    end
    function item:getUsedDelta() return self.usedDelta end
    function item:setUsedDelta(value) self.usedDelta = value end
    function item:getAge() return self.age end
    function item:setAge(value) self.age = value end
    function item:getBloodLevel() return self.bloodLevel end
    function item:setBloodLevel(value) self.bloodLevel = value end
    function item:getDirtiness() return self.dirtiness end
    function item:setDirtiness(value) self.dirtiness = value end
    function item:getWetness() return self.wetness end
    function item:setWetness(value) self.wetness = value end
    function item:getHaveBeenRepaired() return self.repairs end
    function item:setHaveBeenRepaired(value) self.repairs = value end
    function item:isCooked() return self.cooked end
    function item:setCooked(value) self.cooked = value == true end
    function item:isActivated() return self.activated end
    function item:setActivated(value) self.activated = value == true end
    function item:getKeyId() return self.keyId or -1 end
    function item:setKeyId(value) self.keyId = value end
    if item.__class == "Food" then
        function item:getBaseHunger() return self.baseHunger end
        function item:setBaseHunger(value) self.baseHunger = value end
        function item:getHungerChange() return self.hungerChange end
        function item:getHungChange() return self.hungerChange end
        function item:setHungChange(value) self.hungerChange = value end
        function item:getThirstChange()
            if self.burnt then return (self.thirstChange or 0) / 5 end
            if self.cooked then return (self.thirstChange or 0) / 2 end
            return self.thirstChange
        end
        function item:getThirstChangeUnmodified() return self.thirstChange end
        function item:setThirstChange(value) self.thirstChange = value end
        function item:getBoredomChange()
            return (self.boredomChange or 0) + (self.rotten and 20 or 0)
        end
        function item:getBoredomChangeUnmodified() return self.boredomChange end
        function item:setBoredomChange(value) self.boredomChange = value end
        function item:getUnhappyChange()
            return (self.unhappyChange or 0) + (self.rotten and 20 or 0)
        end
        function item:getUnhappyChangeUnmodified() return self.unhappyChange end
        function item:setUnhappyChange(value) self.unhappyChange = value end
        function item:getCalories() return self.calories end
        function item:setCalories(value) self.calories = value end
        function item:getCarbohydrates() return self.carbohydrates end
        function item:setCarbohydrates(value) self.carbohydrates = value end
        function item:getLipids() return self.lipids end
        function item:setLipids(value) self.lipids = value end
        function item:getProteins() return self.proteins end
        function item:setProteins(value) self.proteins = value end
        function item:getHeat() return self.heat end
        function item:setHeat(value) self.heat = value end
        function item:getFreezingTime() return self.freezingTime end
        function item:setFreezingTime(value) self.freezingTime = value end
        function item:getPoisonPower() return self.poisonPower end
        function item:setPoisonPower(value) self.poisonPower = value end
        function item:getPoisonDetectionLevel() return self.poisonDetection end
        function item:setPoisonDetectionLevel(value) self.poisonDetection = value end
        function item:getUseForPoison() return self.useForPoison end
        function item:setUseForPoison(value) self.useForPoison = value end
        function item:getLastCookMinute() return self.lastCookMinute end
        function item:setLastCookMinute(value) self.lastCookMinute = value end
        function item:isCookedInMicrowave() return self.microwaved end
        function item:setCookedInMicrowave(value) self.microwaved = value == true end
        function item:isPackaged() return self.packaged end
        function item:setPackaged(value) self.packaged = value == true end
        function item:isbDangerousUncooked() return self.dangerousUncooked end
        function item:setbDangerousUncooked(value) self.dangerousUncooked = value == true end
        function item:isRemoveNegativeEffectOnCooked() return self.removeNegativeWhenCooked end
        function item:setRemoveNegativeEffectOnCooked(value)
            self.removeNegativeWhenCooked = value == true
        end
    end
    function item:getFluidContainer() return self.fluid end
    function item:getAllWeaponParts() return self.weaponParts or {} end
    function item:attachWeaponPart(part)
        self.weaponParts = self.weaponParts or {}
        self.weaponParts[#self.weaponParts + 1] = part
    end
    function item:getCurrentAmmoCount() return self.currentAmmo or 0 end
    function item:setCurrentAmmoCount(value) self.currentAmmo = value end
    function item:isContainsClip() return self.containsClip == true end
    function item:setContainsClip(value) self.containsClip = value == true end
    function item:isRoundChambered() return self.roundChambered == true end
    function item:setRoundChambered(value) self.roundChambered = value == true end
    function item:isJammed() return self.jammed == true end
    function item:setJammed(value) self.jammed = value == true end
    function item:getFireMode() return self.fireMode end
    function item:setFireMode(value) self.fireMode = value end
    function item:isMemento()
        return self.memento == true or self.itemType == "Base.Photo"
            or self.itemType == "Base.Locket"
    end
    function item:hasTag(tag) return self.tags and self.tags[tag] == true end
    function item:getInventory() return self.nestedInventory end
    return item
end

local function makeInventory(initial)
    local inventory = { items = initial or {} }
    for _, item in ipairs(inventory.items) do item.container = inventory end
    function inventory:getItems() return self.items end
    function inventory:AddItem(value)
        local item
        if type(value) == "table" then
            item = value
        elseif string.find(tostring(value), "Base.Bag_", 1, true) == 1 then
            item = makeItem(value, { nestedInventory = makeInventory() })
        elseif string.find(tostring(value), "WaterBottle", 1, true) ~= nil then
            item = makeItem(value, { fluid = makeFluid() })
        elseif value == "Base.TestMeal" or value == "Base.Rabbitmeat" then
            item = makeItem(value, { __class = "Food" })
        elseif tostring(value) == "Base.TestDrainable" then
            item = makeItem(value, { __class = "DrainableComboItem" })
        elseif tostring(value) == "Base.ActiveByDefault" then
            item = makeItem(value, { activated = true })
        else
            item = makeItem(value)
        end
        self.items[#self.items + 1] = item
        item.container = self
        return item
    end
    function inventory:Remove(item)
        for index, candidate in ipairs(self.items) do
            if candidate == item then
                table.remove(self.items, index)
                item.container = nil
                return true
            end
        end
        return false
    end
    function inventory:contains(item)
        for _, candidate in ipairs(self.items) do if candidate == item then return true end end
        return false
    end
    return inventory
end

local function emptyList()
    local list = {}
    function list:size() return 0 end
    function list:get() return nil end
    return list
end

local function makeBody()
    local body = { health = 100, infected = false, parts = emptyList() }
    function body:getOverallBodyHealth() return self.health end
    function body:getHealth() return self.health end
    function body:isInfected() return self.infected end
    function body:getInfectionTime() return self.infectionTime or -1 end
    function body:getInfectionMortalityDuration() return self.mortality or -1 end
    function body:getApparentInfectionLevel() return 0 end
    function body:getBodyParts() return self.parts end
    function body:setInfected(value) self.infected = value == true end
    function body:setInfectionTime(value) self.infectionTime = value end
    function body:setInfectionMortalityDuration(value) self.mortality = value end
    function body:setOverallBodyHealth(value) self.health = value end
    return body
end

local function makeActor(square, inventory)
    local actor = {
        __class = "IsoPlayer",
        owned = true,
        square = square,
        inventory = inventory or makeInventory(),
        data = {},
        body = makeBody(),
        health = 100,
        wornOrder = {}, wornByLocation = {}, wornLocations = {},
        attachedOrder = {}, attachedByLocation = {}, attachedLocations = {},
    }
    actor.stats = { hunger = 0.2, thirst = 0.2 }
    function actor.stats:get(stat)
        if stat == CharacterStat.HUNGER then return self.hunger end
        if stat == CharacterStat.THIRST then return self.thirst end
        return 0
    end
    function actor.stats:set(stat, value)
        if stat == CharacterStat.HUNGER then self.hunger = value return true end
        if stat == CharacterStat.THIRST then self.thirst = value return true end
        return false
    end
    function actor:getModData() return self.data end
    function actor:getAlreadyReadPages(fullType)
        return self.nativeReadingPages and self.nativeReadingPages[fullType] or 0
    end
    function actor:setAlreadyReadPages(fullType, pages)
        self.nativeReadingPages = self.nativeReadingPages or {}
        self.nativeReadingPages[fullType] = pages
    end
    function actor:getCurrentSquare() return self.square end
    function actor:getSquare() return self.square end
    function actor:getX() return self.square:getX() + 0.5 end
    function actor:getY() return self.square:getY() + 0.5 end
    function actor:getZ() return self.square:getZ() end
    function actor:isDead() return false end
    function actor:getInventory() return self.inventory end
    function actor:getPrimaryHandItem() return self.primary end
    function actor:setPrimaryHandItem(item) self.primary = item end
    function actor:getSecondaryHandItem() return self.secondary end
    function actor:setSecondaryHandItem(item) self.secondary = item end
    function actor:getWornItems()
        local owner = self
        return {
            size = function() return #owner.wornOrder end,
            get = function(_, index)
                local item = owner.wornOrder[index + 1]
                if not item then return nil end
                return {
                    getItem = function() return item end,
                    getLocation = function() return owner.wornLocations[item] end,
                }
            end,
        }
    end
    function actor:getWornItem(location) return self.wornByLocation[location] end
    function actor:setWornItem(location, item)
        local prior = self.wornByLocation[location]
        if prior then self:removeWornItem(prior) end
        self.wornByLocation[location] = item
        self.wornLocations[item] = location
        self.wornOrder[#self.wornOrder + 1] = item
    end
    function actor:removeWornItem(item)
        local location = self.wornLocations[item]
        if location then self.wornByLocation[location] = nil end
        self.wornLocations[item] = nil
        for index = #self.wornOrder, 1, -1 do
            if self.wornOrder[index] == item then table.remove(self.wornOrder, index) end
        end
    end
    function actor:getAttachedItems()
        local owner = self
        return {
            size = function() return #owner.attachedOrder end,
            get = function(_, index)
                local item = owner.attachedOrder[index + 1]
                if not item then return nil end
                return {
                    getItem = function() return item end,
                    getLocation = function() return owner.attachedLocations[item] end,
                }
            end,
        }
    end
    function actor:getAttachedItem(location) return self.attachedByLocation[location] end
    function actor:setAttachedItem(location, item)
        local prior = self.attachedByLocation[location]
        if prior then self:removeAttachedItem(prior) end
        self.attachedByLocation[location] = item
        self.attachedLocations[item] = location
        self.attachedOrder[#self.attachedOrder + 1] = item
    end
    function actor:removeAttachedItem(item)
        local location = self.attachedLocations[item]
        if location then self.attachedByLocation[location] = nil end
        self.attachedLocations[item] = nil
        for index = #self.attachedOrder, 1, -1 do
            if self.attachedOrder[index] == item then table.remove(self.attachedOrder, index) end
        end
    end
    function actor:getBodyDamage() return self.body end
    function actor:getHealth() return self.health end
    function actor:setHealth(value) self.health = value end
    function actor:getStats() return self.stats end
    function actor:getPerkList() return {} end
    function actor:getXp() return {} end
    function actor:getMoodles() return {} end
    function actor:getEmitter() return {} end
    function actor:getVisual() return {} end
    function actor:getOutfitName() return "" end
    function actor:getDisplayName() return "Persistence Fellow" end
    return actor
end

local square = { x = 20, y = 30, z = 0 }
function square:getX() return self.x end
function square:getY() return self.y end
function square:getZ() return self.z end

local provider = { testOnly = true, spawned = {} }
function provider:isActor(actor) return actor and actor.owned == true end
function provider:spawn(spawnSquare)
    local generated = makeItem("Base.GeneratedOutfit")
    local actor = makeActor(spawnSquare, makeInventory({ generated }))
    actor:setWornItem("TorsoExtra", generated)
    if self.rejectWornLocation ~= nil then
        local setWornItem = actor.setWornItem
        local rejectedLocation = self.rejectWornLocation
        function actor:setWornItem(location, item)
            if location == rejectedLocation then
                error("unsupported saved body location: " .. tostring(location))
            end
            return setWornItem(self, location, item)
        end
    end
    if self.silentWornLocation ~= nil then
        local setWornItem = actor.setWornItem
        local silentLocation = self.silentWornLocation
        function actor:setWornItem(location, item)
            if location == silentLocation then return true end
            return setWornItem(self, location, item)
        end
    end
    if self.silentPrimary == true then
        function actor:setPrimaryHandItem(item)
            if item == nil then self.primary = nil end
            return true
        end
    end
    self.spawned[#self.spawned + 1] = actor
    return actor
end
function provider:remove(actor)
    actor.owned = false
    return true
end

check(SC.Actor._setProviderForTests(provider), "test provider installed")

local original = makeActor(square)
local oldMemory = { kind = "shared_escape", at = 500, impact = 1, praised = false }
local record, registerReason = SC.Registry.register(original, {
    id = "sc-character-migration",
    recruited = true,
    identity = { forename = "Morgan", surname = "Reed", gender = "female" },
    state = {
        order = { current = "follow", followDistance = 3, scavenge = true,
            movementMode = "walk", combatStance = "defensive" },
        personality = {
            archetype = "steady", trust = 37, bond = 24, morale = 61, stress = 18,
            memories = { oldMemory },
            background = { occupation = "mechanic", home = "rosewood" },
            care = { treatments = 2 }, reveals = { background = 2 },
            timeTogetherMs = 7200000, lastEncouragedAt = 321,
        },
        downtime = {},
    },
})
check(record ~= nil, registerReason)
check(SC.Commands.restore(original, record), "old 0.13.0-style command state normalizes")
local normalized = SC.Commands.peek(original)
local initialProfile = SC.Personality.copy(normalized.personalityProfile)
local initialObjectiveId = normalized.objectives.active and normalized.objectives.active.id
local initialObjectiveSerial = normalized.objectives.serial
local initialKeepsakeKey = normalized.possessions.keepsake.key
local initialCount = #original.inventory.items
check(normalized.trust == 37 and normalized.bond == 24 and normalized.morale == 61
    and normalized.stress == 18 and normalized.timeTogetherMs == 7200000
    and normalized.lastEncouragedAt == 321
    and #normalized.memories == 1 and normalized.memories[1].kind == "shared_escape",
    "0.13.0 relationship values and memories survive additive normalization")
check(initialProfile.version == 2 and normalized.personality ~= "steady"
    and initialObjectiveId ~= nil and initialObjectiveSerial == 1
    and initialKeepsakeKey == "sc-character-migration:keepsake:1",
    "old state receives one deterministic profile, objective, and keepsake")

check(SC.Commands.restore(original, record), "normalization may safely run again")
local normalizedAgain = SC.Commands.peek(original)
check(normalizedAgain.personalityProfile.archetype == initialProfile.archetype
    and normalizedAgain.personalityProfile.courage == initialProfile.courage
    and normalizedAgain.objectives.serial == initialObjectiveSerial
    and normalizedAgain.objectives.active.id == initialObjectiveId
    and normalizedAgain.possessions.keepsake.key == initialKeepsakeKey
    and #original.inventory.items == initialCount,
    "repeated migration is deterministic and idempotent")

local keepsakeItem, rootDepth = SC.PersonalItems.find(original, initialKeepsakeKey)
check(keepsakeItem ~= nil and rootDepth == 0, "migrated keepsake starts in root inventory")
local nested = makeInventory()
local bag = makeItem("Base.Bag_Schoolbag", {
    nestedInventory = nested, favorite = true, modData = { role = "medical", nested = { rank = 2 } },
})
original.inventory:AddItem(bag)
original.inventory:Remove(keepsakeItem)
nested:AddItem(keepsakeItem)
local bottle = makeItem("Base.WaterBottleFull", {
    fluid = makeFluid({ Water = 0.7, Coffee = 0.2 }), uses = 3,
    age = 1.25, cooked = true,
})
nested:AddItem(bottle)
local drainable = makeItem("Base.TestDrainable", {
    __class = "DrainableComboItem", uses = 3,
    currentUsesFloat = 0.35, usedDelta = 0.65,
})
nested:AddItem(drainable)
local exactKey = makeItem("Base.Key1", { keyId = 41277 })
local exactUses = makeItem("Base.TestUses", { uses = 1, useDelta = 0.03125 })
exactUses:setName("Kept item label")
exactUses:setCustomName(true)
local notebook = makeItem("Base.Notebook", {
    customTitle = "Reverend Mabry's last sermons", lockedBy = "Thor",
    pages = { [1] = "Sermon forty-one.\nKeep the lights on.", [12] = "The last sermon." },
})
original.inventory:AddItem(notebook)
local meal = makeItem("Base.TestMeal", {
    __class = "Food", uses = 1, baseHunger = -0.72,
    hungerChange = -0.25, thirstChange = -0.11, boredomChange = -7,
    unhappyChange = -13, calories = 843.5, carbohydrates = 61.25,
    lipids = 24.5, proteins = 37.75, heat = 1.4, freezingTime = 22.5,
    poisonPower = 9, poisonDetection = 4, useForPoison = 2,
    lastCookMinute = 18, microwaved = false, packaged = false, cooked = true,
    rotten = true,
    dangerousUncooked = true, removeNegativeWhenCooked = false,
})
local inactiveItem = makeItem("Base.ActiveByDefault", { activated = false })
original.inventory:AddItem(exactKey)
original.inventory:AddItem(exactUses)
original.inventory:AddItem(meal)
original.inventory:AddItem(inactiveItem)
local scope = makeItem("Base.x4Scope", { condition = 7, modData = { zeroed = true } })
local weapon = makeItem("Base.VarmintRifle", {
    __class = "HandWeapon", condition = 4, repairs = 2, bloodLevel = 0.35,
    dirtiness = 0.6, wetness = 18, currentAmmo = 5, containsClip = true,
    roundChambered = true, jammed = false, fireMode = "Single", weaponParts = { scope },
})
local jacket = makeItem("Base.Jacket_Police", { condition = 6, bloodLevel = 0.45 })
local knife = makeItem("Base.HuntingKnife", { condition = 8 })
-- A loaded spare magazine (LF-02): not a HandWeapon, but it tracks its rounds via
-- getCurrentAmmoCount/setCurrentAmmoCount and must keep them across save/restore.
local magazine = makeItem("Base.556Clip", { currentAmmo = 15 })
-- Build 42's base InventoryItem does not expose getInventory(); only real
-- InventoryContainer items do. A failed method lookup returns an error string
-- through SCCall and must never be mistaken for a nested container object.
knife.getInventory = nil
original.inventory:AddItem(weapon)
original.inventory:AddItem(magazine)
original.inventory:AddItem(jacket)
original.inventory:AddItem(knife)
original:setPrimaryHandItem(weapon)
original:setSecondaryHandItem(weapon)
original:setWornItem("Back", bag)
original:setWornItem("Jacket", jacket)
original:setAttachedItem("Belt Left", knife)
original.data.SC_ManualWeaponSerial = 7
original.data.LF_LootReturnPending = true
original.data.LF_LootReturnRetryAt = 180000
original.data.SC_ReadingPages = { ["Base.BookCarpentry1"] = 27, ["Base.BookMechanic1"] = 8,
    ["Base.BookInvalid"] = 4.5, ["unqualified"] = 11 }
weapon:getModData().SC_ManualEquipFor = record.id
weapon:getModData().SC_ManualEquipSerial = 7
knife:getModData().SC_ManualEquipFor = record.id
knife:getModData().SC_ManualEquipSerial = 6
local captured, captureReason = SC.Persistence.captureRecord(record)
check(captured ~= nil,
    "plain native items without getInventory still capture: " .. tostring(captureReason))
check(captured.order.manualWeaponSerial == 7,
    "weapon choice generation is captured explicitly alongside the weapon priority")
check(captured.lootReturnPending == true and captured.lootReturnRetryAt == 180000,
    "pending loot delivery is explicitly captured for a reconstructed companion")
check(captured.readingPages["Base.BookCarpentry1"] == 27
    and captured.readingPages["Base.BookMechanic1"] == 8
    and captured.readingPages["Base.BookInvalid"] == nil and captured.readingPages.unqualified == nil,
    "save captures exact qualified reading pages independently of malformed book entries")
do
    SC.Persistence.finishRestoredActor(original,{id=record.id,restorePrimaryOnly=true,pickupNativeIds=true})
    check(record.runtime.restorePrimaryOnly==true,"restored dormant camp resident retains its primary-only policy")
    local dormant=SC.Persistence.captureRecord(record)
    check(dormant.restorePrimaryOnly==true,"cold preview recapture cannot broaden a dormant resident's restore authority")
    local seated=SC.Persistence.captureRecord(record,{stored=false})
    check(seated.restorePrimaryOnly==nil,"native seat capture uses its vehicle restore policy")
    SC.Persistence.finishRestoredActor(original,{id=record.id})
    check(record.runtime.restorePrimaryOnly==nil,"ordinary restoration does not invent a primary-only policy")
    SC.Persistence.finishRestoredActor(original,{id=record.id,pickupNativeIds=true})
    local exact=SC.Persistence.captureRecord(record)
    check(exact and exact.inventory.preserveNativeIds==true,"cold preview recapture retains exact native inventory identities")
    SC.Persistence.finishRestoredActor(original,{id=record.id})
    check(record.runtime.pickupNativeIds==nil,"ordinary records retain their existing inventory policy")
end

do
    original.data.LF_ProductionSawReceipt = {
        orderId = "production-order:stable-baseline", logKey = "stable:log",
        beforeCount = 2,
        beforeIds = "|stable:lf-item:plank-a|stable:lf-item:plank-b|",
        startedAt = 24680,
    }
    local withSawReceipt, sawReceiptReason = SC.Persistence.captureRecord(record)
    original.data.LF_ProductionSawReceipt = nil
    check(withSawReceipt ~= nil and type(withSawReceipt.productionAction) == "table"
            and withSawReceipt.productionAction.beforeIds
                == "|stable:lf-item:plank-a|stable:lf-item:plank-b|",
        "live capture preserves the saw action's stable output baseline: "
            .. tostring(sawReceiptReason))
end

-- Torn sheets from vanilla crafting carry filterLife as a boxed Java Float.
-- Before, that one value made the strict copy refuse the item, and with it
-- the companion's capture and every scheduled save.
do
    local sheets = makeItem("Base.RippedSheets", {
        modData = { filterLife = SC_TEST_BOXED_FLOAT, handle = SC_TEST_JAVA_OBJECT },
    })
    original.inventory:AddItem(sheets)
    local withSheets, sheetsReason = SC.Persistence.captureRecord(record)
    original.inventory:Remove(sheets)
    local saved
    for _, entry in ipairs(withSheets and withSheets.inventory.roots or {}) do
        if entry.type == "Base.RippedSheets" then saved = entry break end
    end
    check(withSheets ~= nil and saved ~= nil and type(saved.modData) == "table"
            and saved.modData.filterLife == 0.75 and saved.modData.handle == nil,
        "torn sheets with a Java filterLife still save, as a plain number: "
            .. tostring(sheetsReason))
end

-- The Java bridge writes directly into a Kahlua table. If an incompatible
-- bridge ever publishes boxed userdata (or any other malformed scalar), the
-- complete bulk result must be rejected and the proven Lua getter path used.
do
    local priorBridge = SCBridge
    SCBridge = {
        captureItemFacts = function(item, out)
            for key in pairs(out) do out[key] = nil end
            out.type = item:getFullType()
            out.condition = { boxedJavaNumber = true }
            out.favorite = false
            return 0
        end,
    }
    local fallback, fallbackReason = SC.Persistence.captureRecord(record)
    SCBridge = priorBridge
    local weaponFallback
    for _, entry in ipairs(fallback and fallback.inventory.roots or {}) do
        if entry.type == "Base.VarmintRifle" then weaponFallback = entry break end
    end
    check(fallback ~= nil and weaponFallback ~= nil and weaponFallback.condition == 4,
        "malformed native item facts fall back to typed Lua capture: "
            .. tostring(fallbackReason))
end

-- A staged save must reject an internally mixed actor snapshot when inventory
-- identity changes during capture, retry only that actor, and then atomically
-- publish the stable retry. Mutate on the captureRecord getInventory call after
-- the first before-signature has already been collected.
do
    local priorGetInventory = original.getInventory
    local inventoryReads = 0
    local churnItem = makeItem("Base.StagedSaveChurn")
    function original:getInventory()
        inventoryReads = inventoryReads + 1
        if inventoryReads == 2 then self.inventory:AddItem(churnItem) end
        return priorGetInventory(self)
    end
    local stagedStore = SC_TEST_SET_WORLD_STORE({ document = { sentinel = "stable-prior" } })
    local stagedPlayer = { getModData = function() return {} end }
    local priorTimestamp = getTimestampMs
    local stagedClock = 4000
    getTimestampMs = function()
        stagedClock = stagedClock + 0.2
        return stagedClock
    end
    local requested, requestReason = SC.Persistence.requestScheduledSave(stagedPlayer)
    local status, outgoing
    if requested then
        for _ = 1, 20000 do
            status, outgoing = SC.Persistence.pulse()
            if status ~= "yielded" then break end
        end
    end
    getTimestampMs = priorTimestamp
    original.getInventory = priorGetInventory
    original.inventory:Remove(churnItem)
    check(requested == true and status == "complete"
            and type(outgoing) == "table" and stagedStore.document == outgoing
            and outgoing.companions[record.id].inventory.count
                == captured.inventory.count + 1
            and inventoryReads >= 6,
        "scheduled save retries a churning actor and atomically publishes only its stable retry: "
            .. tostring(requestReason) .. "/" .. tostring(status) .. "/"
            .. tostring(outgoing) .. " reads=" .. tostring(inventoryReads))
end

-- Scheduled captures yield between items. A companion that drops an item
-- mid-walk shrinks the live Java list; the capture must report ordinary churn
-- instead of indexing past the end (IndexOutOfBoundsException in Build 42).
do
    local inventory = original.inventory
    local priorGetItems = inventory.getItems
    local priorVitalsCapture = SC.Vitals.capture
    local keep, vanish = makeItem("Base.ShrinkKeep"), makeItem("Base.ShrinkVanish")
    inventory:AddItem(keep)
    inventory:AddItem(vanish)
    local keepIndex = #inventory.items - 2
    local armed, shrunkOnce, outOfRange = false, false, 0
    local strict = {}
    function strict:size() return #inventory.items end
    function strict:get(index)
        if index >= #inventory.items then
            outOfRange = outOfRange + 1
            error("IndexOutOfBoundsException: Index " .. tostring(index))
        end
        local value = inventory.items[index + 1]
        if armed and index == keepIndex and not shrunkOnce then
            shrunkOnce = true
            inventory:Remove(vanish)
        end
        return value
    end
    function inventory:getItems() return strict end
    -- captureRecord captures vitals immediately before walking the inventory;
    -- the keepsake lookup before that must not consume the one-shot shrink.
    SC.Vitals.capture = function(...)
        armed = true
        return priorVitalsCapture(...)
    end
    local shrunk, shrinkReason = SC.Persistence.captureRecord(record)
    SC.Vitals.capture = priorVitalsCapture
    inventory.getItems = priorGetItems
    inventory:Remove(keep)
    inventory:Remove(vanish)
    check(shrunkOnce and shrunk == nil and outOfRange == 0
            and shrinkReason == "inventory changed during capture",
        "an item removed mid-capture is churn, never an out-of-range native list read: "
            .. tostring(shrinkReason) .. " outOfRange=" .. tostring(outOfRange))
end

-- Per-actor before/after signatures are insufficient when ownership moves
-- between actors after the earlier owner has already been captured. Exercise
-- both directions and require the final global barrier to preserve the prior
-- complete document rather than publishing a duplicate or omission.
do
    local actorA = makeActor(square)
    local actorB = makeActor(square)
    local recordA = SC.Registry.register(actorA, {
        id = "sc-000-cross-owner-a", recruited = true,
        identity = { forename = "Cross", surname = "A", gender = "female" },
        state = { order = { current = "follow" }, personality = {}, downtime = {} },
    })
    local recordB = SC.Registry.register(actorB, {
        id = "sc-zzz-cross-owner-b", recruited = true,
        identity = { forename = "Cross", surname = "B", gender = "male" },
        state = { order = { current = "follow" }, personality = {}, downtime = {} },
    })
    check(recordA ~= nil and recordB ~= nil, "cross-owner actors register for staging test")

    local stagedPlayer = { getModData = function() return {} end }
    local priorTimestamp = getTimestampMs
    local stagedClock = 6000
    getTimestampMs = function()
        stagedClock = stagedClock + 0.2
        return stagedClock
    end

    local function runCrossOwnerTransfer(source, destination, label)
        check(SC.Persistence.reset() == true, label .. " resets scheduled state")
        local transferred = makeItem("Base.CrossOwnerEvidence")
        source.inventory:AddItem(transferred)
        local priorGetInventory = actorB.getInventory
        local moved = false
        function actorB:getInventory()
            if not moved then
                moved = true
                source.inventory:Remove(transferred)
                destination.inventory:AddItem(transferred)
            end
            return priorGetInventory(self)
        end
        local priorDocument = { sentinel = label }
        local stagedStore = SC_TEST_SET_WORLD_STORE({ document = priorDocument })
        local requested, requestReason = SC.Persistence.requestScheduledSave(stagedPlayer)
        local status, reason
        if requested then
            for _ = 1, 20000 do
                status, reason = SC.Persistence.pulse()
                if status ~= "yielded" then break end
            end
        end
        actorB.getInventory = priorGetInventory
        destination.inventory:Remove(transferred)
        local published = stagedStore.document
        local function evidenceCount(recordId)
            local count = 0
            local entry = type(published) == "table" and type(published.companions) == "table"
                and published.companions[recordId] or nil
            local inventory = type(entry) == "table" and entry.inventory or nil
            for _, root in ipairs(type(inventory) == "table" and inventory.roots or {}) do
                if root.type == "Base.CrossOwnerEvidence" then count = count + 1 end
            end
            return count
        end
        local sourceId = source == actorA and recordA.id or recordB.id
        local destinationId = destination == actorA and recordA.id or recordB.id
        -- The earlier owner's staged copy is stale at the barrier. Recapture
        -- only that owner and publish one coherent document: the item appears
        -- exactly once with its final owner, never duplicated or dropped.
        check(requested == true and moved == true and status == "complete"
                and published ~= priorDocument
                and evidenceCount(destinationId) == 1 and evidenceCount(sourceId) == 0,
            label .. " recaptures the changed owner and publishes the item once: "
                .. tostring(requestReason) .. "/" .. tostring(status) .. "/"
                .. tostring(reason) .. " source=" .. tostring(evidenceCount(sourceId))
                .. " destination=" .. tostring(evidenceCount(destinationId)))
    end

    runCrossOwnerTransfer(actorA, actorB, "earlier-to-later transfer")
    runCrossOwnerTransfer(actorB, actorA, "later-to-earlier transfer")

    -- An owner whose inventory keeps moving after every recapture must still
    -- fail closed once the bounded retry budget is spent.
    do
        check(SC.Persistence.reset() == true, "perpetual commit churn resets scheduled state")
        local priorRecords = SC.Registry.records
        local barrierReads, churned, churnRequested = 0, {}, false
        SC.Registry.records = function(...)
            if churnRequested then
                barrierReads = barrierReads + 1
                local item = makeItem("Base.CommitChurn")
                churned[#churned + 1] = item
                actorA.inventory:AddItem(item)
            end
            return priorRecords(...)
        end
        local churnPrior = { sentinel = "perpetual-commit-churn" }
        local churnStore = SC_TEST_SET_WORLD_STORE({ document = churnPrior })
        churnRequested = SC.Persistence.requestScheduledSave(stagedPlayer) == true
        local churnStatus, churnReason
        if churnRequested then
            for _ = 1, 20000 do
                churnStatus, churnReason = SC.Persistence.pulse()
                if churnStatus ~= "yielded" then break end
            end
        end
        SC.Registry.records = priorRecords
        for _, item in ipairs(churned) do actorA.inventory:Remove(item) end
        check(churnRequested and churnStatus == "failed"
                and churnStore.document == churnPrior and barrierReads >= 3
                and string.find(tostring(churnReason), "inventory", 1, true) ~= nil,
            "an owner that keeps changing after bounded recaptures preserves the prior document: "
                .. tostring(churnStatus) .. "/" .. tostring(churnReason)
                .. " barriers=" .. tostring(barrierReads))
    end

    -- Real time spent paused, loading or with the background lane shed is not
    -- capture work: even a gap beyond the active-work cap must not expire a
    -- healthy save. The cap measures scheduled work, not wall time while this
    -- background lane is paused or shed.
    local function runPausedJob(label, pauseMs)
        check(SC.Persistence.reset() == true, label .. " resets scheduled state")
        local priorTimestamp = getTimestampMs
        local pauseClock = 50000
        getTimestampMs = function()
            pauseClock = pauseClock + 0.2
            return pauseClock
        end
        local pausedPrior = { sentinel = label }
        local pausedStore = SC_TEST_SET_WORLD_STORE({ document = pausedPrior })
        local requested = SC.Persistence.requestScheduledSave(stagedPlayer)
        local status, reason, pulses = nil, nil, 0
        if requested then
            for _ = 1, 20000 do
                pulses = pulses + 1
                if pulses == 2 then pauseClock = pauseClock + pauseMs end
                status, reason = SC.Persistence.pulse()
                if status ~= "yielded" then break end
            end
        end
        getTimestampMs = priorTimestamp
        return requested == true, status, reason, pausedStore.document ~= pausedPrior
    end
    local pausedOk, pausedStatus, pausedReason, pausedPublished =
        runPausedJob("paused staging", 60000)
    check(pausedOk and pausedStatus == "complete" and pausedPublished,
        "a paused game does not expire an otherwise healthy scheduled save: "
            .. tostring(pausedStatus) .. "/" .. tostring(pausedReason))
    local cappedOk, cappedStatus, cappedReason, cappedPublished =
        runPausedJob("extreme deferred staging", 200000)
    check(cappedOk and cappedStatus == "complete" and cappedPublished,
        "an extreme scheduler deferral does not consume the active-work cap: "
            .. tostring(cappedStatus) .. "/" .. tostring(cappedReason))

    -- With seven companions, busy frames kept deferring the background lane
    -- by a few hundred milliseconds and every scheduled save expired. A delay
    -- past the grace moves the deadline, and each tracked actor adds its own
    -- capture allowance within the hard cap.
    do
        check(SC.Persistence.reset() == true, "deferred staging resets scheduled state")
        local priorTimestamp = getTimestampMs
        local deferredClock = 10000000
        getTimestampMs = function() return deferredClock end
        SC_TEST_SET_WORLD_STORE({ document = { sentinel = "deferred staging" } })
        local requested = SC.Persistence.requestScheduledSave(stagedPlayer)
        local job = SC.Persistence._scheduledSaveForTests()
        local tracked = 0
        for _, entry in ipairs(SC.Registry.records()) do
            if entry.recruited == true or type(entry.factionId) == "string" then
                tracked = tracked + 1
            end
        end
        local expected = math.min(SC.Config.get("persistenceCaptureHardDeadlineMs"),
            SC.Config.get("persistenceCaptureDeadlineMs")
                + tracked * SC.Config.get("persistenceCapturePerActorMs"))
        local allowance = job and (job.deadline - job.startedAt) or nil
        local before = job and job.deadline or 0
        local hardBefore = job and job.hardDeadline or 0
        deferredClock = deferredClock + 400
        SC.Persistence.pulse()
        local moved = job and (job.deadline - before) or nil
        local hardMoved = job and (job.hardDeadline - hardBefore) or nil
        getTimestampMs = priorTimestamp
        SC.Persistence.reset()
        check(requested == true and tracked > 0 and allowance == expected
                and moved == 400 - SC.Config.get("persistencePulseGapGraceMs")
                and hardMoved == moved,
            "a deferred pulse moves both active-work deadlines, and each actor adds capture time: "
                .. tostring(allowance) .. "/" .. tostring(expected) .. " moved="
                .. tostring(moved) .. "/" .. tostring(hardMoved))
    end

    local function runBarrierJob(label, expected, shouldConverge)
        local priorDocument = { sentinel = label }
        local stagedStore = SC_TEST_SET_WORLD_STORE({ document = priorDocument })
        local requested, requestReason = SC.Persistence.requestScheduledSave(stagedPlayer)
        local status, reason
        if requested then
            for _ = 1, 20000 do
                status, reason = SC.Persistence.pulse()
                if status ~= "yielded" then break end
            end
        end
        if shouldConverge then
            check(requested == true and status == "complete"
                    and stagedStore.document ~= priorDocument,
                label .. " restarts from a fresh coherent snapshot: "
                    .. tostring(requestReason) .. "/" .. tostring(status)
                    .. "/" .. tostring(reason))
        else
            check(requested == true and status == "failed"
                    and stagedStore.document == priorDocument
                    and string.find(tostring(reason), expected, 1, true) ~= nil,
                label .. " preserves the prior document after bounded restarts: "
                    .. tostring(requestReason) .. "/" .. tostring(status)
                    .. "/" .. tostring(reason))
        end
    end

    do
        -- Encounter spawn/despawn may change the registry once while a save is
        -- staged. Discard the mixed snapshot and converge on the next stable
        -- registry instead of waiting five seconds with an older document.
        local priorRecords = SC.Registry.records
        local reads, addedRecord = 0, nil
        SC.Registry.records = function(...)
            reads = reads + 1
            if reads == 2 and addedRecord == nil then
                local addedActor = makeActor(square)
                addedRecord = SC.Registry.register(addedActor, {
                    id = "sc-registry-during-capture", recruited = true,
                    identity = { forename = "Registry", surname = "Arrival", gender = "female" },
                    state = { order = { current = "follow" }, personality = {}, downtime = {} },
                })
            end
            return priorRecords(...)
        end
        check(SC.Persistence.reset() == true, "registry-transition save resets scheduled state")
        runBarrierJob("one-time registry transition", "registry changed", true)
        SC.Registry.records = priorRecords
        if addedRecord then SC.Registry.unregister(addedRecord.actor) end
        check(addedRecord ~= nil and reads >= 3,
            "scheduled save observed the registry transition and recaptured the fresh roster")
    end

    local priorVehicle = SC.Vehicle
    local movingX = 10
    local priorActorASquare = actorA.square
    local movingSquare = { x = movingX, y = 12, z = 0 }
    function movingSquare:getX() return self.x end
    function movingSquare:getY() return self.y end
    function movingSquare:getZ() return self.z end
    actorA.square = movingSquare
    SC.Vehicle = {
        stateFor = function(actor)
            if actor ~= actorA then return nil end
            movingX = movingX + 1
            movingSquare.x = movingX
            return {
                stored = false, seat = 1,
                vehicle = { id = 77, script = "Base.CarNormal",
                    x = movingX, y = 12, z = 0 },
            }
        end,
        exportStored = function() return {} end,
    }
    check(SC.Persistence.reset() == true, "moving vehicle save resets scheduled state")
    local movingPrior = { sentinel = "moving-vehicle" }
    local movingStore = SC_TEST_SET_WORLD_STORE({ document = movingPrior })
    local movingRequested = SC.Persistence.requestScheduledSave(stagedPlayer)
    local movingStatus, movingDocument
    if movingRequested then
        for _ = 1, 20000 do
            movingStatus, movingDocument = SC.Persistence.pulse()
            if movingStatus ~= "yielded" then break end
        end
    end
    local movingRecord = movingDocument and movingDocument.companions[recordA.id]
    check(movingRequested == true and movingStatus == "complete"
            and movingStore.document == movingDocument and movingRecord ~= nil
            and movingRecord.vehicle.vehicle.x == movingX
            and movingRecord.position.x == movingX,
        "ordinary vehicle motion preserves ownership and publishes fresh placement: status="
            .. tostring(movingStatus) .. " record=" .. tostring(movingRecord)
            .. " expectedX=" .. tostring(movingX) .. " vehicleX="
            .. tostring(movingRecord and movingRecord.vehicle
                and movingRecord.vehicle.vehicle and movingRecord.vehicle.vehicle.x)
            .. " positionX=" .. tostring(movingRecord and movingRecord.position
                and movingRecord.position.x))
    actorA.square = priorActorASquare

    local seatReads = 0
    SC.Vehicle = {
        stateFor = function(actor)
            if actor ~= actorA then return nil end
            seatReads = seatReads + 1
            return {
                stored = false, seat = seatReads == 1 and 1 or 2,
                vehicle = { id = 77, script = "Base.CarNormal", x = 10, y = 12, z = 0 },
            }
        end,
        exportStored = function() return {} end,
    }
    check(SC.Persistence.reset() == true, "vehicle seat barrier resets scheduled state")
    runBarrierJob("actor vehicle seat transition", "actor vehicle state changed", true)

    local vehicleChanged = false
    SC.Vehicle = {
        stateFor = function(actor)
            if actor == actorA and vehicleChanged then
                return { stored = false, seat = 1,
                    vehicle = { id = 78, script = "Base.CarNormal",
                        x = 10, y = 12, z = 0 } }
            end
            return nil
        end,
        exportStored = function() return {} end,
    }
    local priorBGetInventory = actorB.getInventory
    function actorB:getInventory()
        vehicleChanged = true
        return priorBGetInventory(self)
    end
    check(SC.Persistence.reset() == true, "actor vehicle barrier resets scheduled state")
    runBarrierJob("actor vehicle transition", "actor vehicle state changed", true)
    actorB.getInventory = priorBGetInventory

    local vehicleExports = 0
    SC.Vehicle = {
        stateFor = function() return nil end,
        exportStored = function()
            vehicleExports = vehicleExports + 1
            if vehicleExports == 1 then return {} end
            return { ["sc-stored-transition"] = { id = "sc-stored-transition" } }
        end,
    }
    check(SC.Persistence.reset() == true, "stored vehicle barrier resets scheduled state")
    runBarrierJob("virtual vehicle transition", "vehicle storage changed", true)
    SC.Vehicle = priorVehicle

    local priorTrade = SC.Trade
    local tradeExports = 0
    SC.Trade = {
        export = function()
            tradeExports = tradeExports + 1
            return { sequence = tradeExports }
        end,
    }
    check(SC.Persistence.reset() == true, "trade barrier resets scheduled state")
    runBarrierJob("trade recovery transition", "trade recovery changed", false)
    SC.Trade = priorTrade

    getTimestampMs = priorTimestamp
    SC.Persistence.reset()
    SC.Registry.unregister(actorA)
    SC.Registry.unregister(actorB)
end

local stablePosition = SC.Persistence.noteStablePosition(record, 100)
local originalSquare = original.square
local transientSquare = { x = 91, y = 92, z = 0 }
function transientSquare:getX() return self.x end
function transientSquare:getY() return self.y end
function transientSquare:getZ() return self.z end
original.square = transientSquare
record.runtime.positionUnstableUntil = 1000000000000
local protectedPosition, protectedReason = SC.Persistence._capturePositionForTests(record, original)
check(stablePosition and stablePosition.x == 20 and stablePosition.y == 30
        and protectedPosition and protectedPosition.x == 20 and protectedPosition.y == 30
        and protectedReason == "last_verified_position",
    "a settling or detached native position cannot replace the last verified save tile")
original.square = originalSquare
record.runtime.positionUnstableUntil = nil

do
    local function floorSquare(x, y, z, supported)
        return {
            getX = function() return x end, getY = function() return y end, getZ = function() return z end,
            TreatAsSolidFloor = function() return supported end,
        }
    end
    local departure = floorSquare(37, 40, 2, true)
    local shaft = floorSquare(37, 41, 1, false)
    local landing = floorSquare(37, 41, 0, true)
    local climbProtected, nativeEntry = true, departure
    function original:isCompanionVerticalClimbProtected() return climbProtected end
    function original:getCompanionVerticalClimbEntrySquare() return nativeEntry end

    -- Start with a valid but older XY from before the approach. The native
    -- entry takes precedence, even when persistence first sees an active loop.
    original.square = shaft
    local sampled = SC.Persistence.noteStablePosition(record, 101)
    local duringClimb = SC.Persistence.captureRecord(record)
    check(sampled == nil and record.runtime.lastStablePosition.x == 37
        and record.runtime.lastStablePosition.y == 40 and record.runtime.lastStablePosition.z == 2
        and duringClimb and duringClimb.position.x == 37 and duringClimb.position.z == 2,
        "periodic and synchronous capture both pin the verified climb departure over the intermediate rung")

    nativeEntry = nil
    local afterUnload, retainedReason = SC.Persistence._capturePositionForTests(record, original)
    check(afterUnload and afterUnload.y == 40 and afterUnload.z == 2
        and retainedReason == "last_verified_position",
        "an already verified climb departure survives a subsequent unavailable entry square")

    original.square = landing
    local beforeLanding = SC.Persistence._capturePositionForTests(record, original)
    check(beforeLanding and beforeLanding.z == 2,
        "a solid square under an actor still owned by climbing is not a verified landing")
    climbProtected = false
    local grounded = SC.Persistence.noteStablePosition(record, 102)
    check(grounded and grounded.y == 41 and grounded.z == 0 and record.runtime.climbSaveAnchor == nil,
        "a released climb publishes the actual supported landing on the next sample")

    local priorGridSquare = SC.GameplayUtil.gridSquare
    SC.GameplayUtil.gridSquare = function(x, y, z)
        if x == 37 and y == 41 and z == 0 then return landing end
        if x == 37 and y == 41 and z == 1 then return shaft end
    end
    climbProtected, original.square = true, shaft
    local priorGround = SC.Persistence._capturePositionForTests(record, original)
    local noAnchor = { actor = original, runtime = {} }
    local freshClimb = SC.Persistence._capturePositionForTests(noAnchor, original)
    local unsupported = { actor = original, runtime = { lastStablePosition = {x=37, y=41, z=1} } }
    local unsupportedClimb = SC.Persistence._capturePositionForTests(unsupported, original)
    check(priorGround and priorGround.z == 0 and freshClimb == nil and unsupportedClimb == nil,
        "without native entry proof, only prior loaded solid footing may be used for a climb save")
    nativeEntry = departure
    local nativeOnly = SC.Persistence._capturePositionForTests(noAnchor, original)
    check(nativeOnly and nativeOnly.y == 40 and nativeOnly.z == 2,
        "the native departure is sufficient before the first periodic persistence sample")

    original.isCompanionVerticalClimbProtected, original.getCompanionVerticalClimbEntrySquare = nil, nil
    original.square = originalSquare
    SC.GameplayUtil.gridSquare = priorGridSquare
    SC.Persistence.noteStablePosition(record, 103)
end
check(bottle.fluid.sampleReleased == true,
    "fluid persistence releases the pooled Build 42 sample after exact capture")
check(captured.possessions.keepsake.status == "carried"
    and type(captured.possessions.keepsake.nestedCarried) == "table"
    and captured.possessions.keepsake.nestedCarried.personal.key == initialKeepsakeKey,
    "save capture stores one narrow nested-carried keepsake snapshot")

do
-- LF-01: recoverable retirement. A still-living recruit whose native instance
-- fails the health gate must be preserved into the restore-pending queue (kept by
-- the next save, re-spawned by restorePulse) rather than silently deleted.
local retained, retainReason = SC.Persistence.retainForRecovery(record)
check(retained == true and type(SC.Persistence.pendingSnapshot()[record.id]) == "table",
    "a capturable recruit is retained for recovery in the restore-pending set: " .. tostring(retainReason))

-- Fallback: an actor too broken to capture is recovered from its last verified
-- snapshot instead. Reuse the known-good captured document under a fresh id.
local snapshotDoc = {}
for key, value in pairs(captured) do snapshotDoc[key] = value end
snapshotDoc.id = "sc-recovery-snapshot"
local snapRetained = SC.Persistence.retainForRecovery(
    { id = "sc-recovery-snapshot", recruited = true,
        runtime = { lastStableSnapshot = snapshotDoc } })
check(snapRetained == true
        and type(SC.Persistence.pendingSnapshot()["sc-recovery-snapshot"]) == "table",
    "an uncapturable recruit is recovered from its last verified snapshot")

-- Refusal: with neither a capture nor a snapshot, recovery refuses so the caller
-- blocks the destructive removal instead of losing the companion.
local bareRetained, bareReason = SC.Persistence.retainForRecovery(
    { id = "sc-recovery-none", recruited = true, runtime = {} })
check(bareRetained == false and bareReason == "no_recoverable_snapshot",
    "with no capture and no snapshot, recovery refuses so the caller blocks deletion")

-- R2-02: repeated create -> native-fail -> retire cycles accumulate a bounded
-- retirement history (not reset by successful construction) and quarantine instead
-- of respawning forever; sustained healthy activation clears the history.
local retireDoc = {}
for key, value in pairs(captured) do retireDoc[key] = value end
retireDoc.id = "sc-recovery-retire"
local retireRecord = { id = "sc-recovery-retire", recruited = true,
    runtime = { lastStableSnapshot = retireDoc } }
local maxRetirements = SC.Config.get("recoveryMaxRetirements")
for _ = 1, maxRetirements do
    check(select(1, SC.Persistence.retainForRecovery(retireRecord)) == true,
        "each retirement within the ceiling is retained for recovery")
end
check(SC.Persistence.recoveryRetirements("sc-recovery-retire") == maxRetirements,
    "the retirement history accumulates across cycles and is not reset by construction success")
local quarOk, quarReason = SC.Persistence.retainForRecovery(retireRecord)
check(quarOk == true and quarReason == "quarantined"
        and SC.Persistence.pendingSnapshot()["sc-recovery-retire"].status == "quarantined",
    "exceeding the retirement ceiling quarantines the recovery instead of looping forever")
SC.Persistence.clearRecoveryHistory("sc-recovery-retire")
check(SC.Persistence.recoveryRetirements("sc-recovery-retire") == 0,
    "sustained healthy activation clears the retirement history")
end
check(captured.inventory.schema == 2 and captured.inventory.complete == true
    and captured.inventory.count == 14
    and captured.inventory.equipment.primary ~= nil
    and captured.inventory.equipment.primary == captured.inventory.equipment.secondary
    and #captured.inventory.equipment.worn == 2
    and #captured.inventory.equipment.attached == 1,
    "schema 2 captures a complete tree, shared hand reference, worn slots and weapon part: count="
        .. tostring(captured.inventory.count) .. " worn="
        .. tostring(#captured.inventory.equipment.worn) .. " primary="
        .. tostring(captured.inventory.equipment.primary) .. " secondary="
        .. tostring(captured.inventory.equipment.secondary))

do
    local originalMemories = record.state.personality.memories
    local memoryLimit = SC.Config.get("maxMemories")
    local boundaryMemories = {}
    for index = 1, memoryLimit do
        boundaryMemories[index] = { kind = "boundary", at = index, impact = 1 }
    end
    record.state.personality.memories = boundaryMemories
    local boundary, boundaryReason = SC.Persistence.captureRecord(record)
    check(boundary ~= nil and #boundary.personality.memories == memoryLimit,
        "configured memory boundary copies exactly without truncation: "
            .. tostring(boundaryReason))
    boundaryMemories[memoryLimit + 1] = { kind = "over-boundary", at = 999 }
    local oversized, oversizedReason = SC.Persistence.captureRecord(record)
    check(oversized == nil and string.find(tostring(oversizedReason),
        "exceeds the configured maximum", 1, true) ~= nil,
        "one-over memory list fails actor capture instead of silently truncating")
    record.state.personality.memories = originalMemories
end

do
    local originalInventory = original.inventory
    local originalPrimary = original:getPrimaryHandItem()
    local originalSecondary = original:getSecondaryHandItem()
    original:setPrimaryHandItem(nil)
    original:setSecondaryHandItem(nil)
    original:removeWornItem(bag)
    original:removeWornItem(jacket)
    original:removeAttachedItem(knife)
    local inventoryLimit = SC.Config.get("persistence", "maxSavedInventoryItems")
    local boundaryItems = {}
    for index = 1, inventoryLimit do
        boundaryItems[index] = makeItem("Base.InventoryBoundary" .. tostring(index))
    end
    original.inventory = makeInventory(boundaryItems)
    original:setPrimaryHandItem(boundaryItems[1])
    original:setSecondaryHandItem(boundaryItems[1])
    local boundary, boundaryReason = SC.Persistence.captureRecord(record)
    check(boundary ~= nil and boundary.inventory.count == inventoryLimit,
        "configured inventory boundary captures every item without truncation: "
            .. tostring(boundaryReason) .. " count="
            .. tostring(boundary and boundary.inventory and boundary.inventory.count)
            .. " expected=" .. tostring(inventoryLimit))

    original.inventory:AddItem(makeItem("Base.InventoryBoundaryOver"))
    local oversized, oversizedReason = SC.Persistence.captureRecord(record)
    check(oversized == nil and string.find(tostring(oversizedReason),
        "inventory exceeds the persistence item limit", 1, true) ~= nil,
        "one-over inventory fails actor capture instead of returning a partial tree: "
            .. tostring(oversizedReason))
    local priorDocument = { schema = SC.Identity.saveSchema,
        companions = { untouched = { marker = "keep" } } }
    local saveData = SC_TEST_SET_WORLD_STORE({ document = priorDocument })
    local savePlayer = { getModData = function() return saveData end }
    local saved, saveReason = SC.Persistence.save(savePlayer)
    check(saved == false and saveData.document == priorDocument
            and saveData.document.companions.untouched.marker == "keep",
        "one-over inventory aborts save and preserves the previous document: "
            .. tostring(saveReason))
    original.inventory = originalInventory
    original:setPrimaryHandItem(originalPrimary)
    original:setSecondaryHandItem(originalSecondary)
    original:setWornItem("Back", bag)
    original:setWornItem("Jacket", jacket)
    original:setAttachedItem("Belt Left", knife)
end

SC.Commands.reset(original)
SC.Registry.unregister(original)
local restored, restoreReason
do
    local priorBridge, priorWorkout = SCBridge, SC.NativeWorkout
    local nativeActor, loanActor, loanWasPublished, loanCalls
    captured.fitnessSnapshot = "LF1:42:QUJD"
    SCBridge = {
        restoreCompanionFitness = function(actor, payload)
            check(payload == captured.fitnessSnapshot and SC.Registry.idOf(actor) == nil,
                "native fitness is applied before the provisional actor is published")
            nativeActor = actor
            return true
        end,
    }
    SC.NativeWorkout = {
        restoreLoan = function(actor)
            loanWasPublished = actor == nativeActor and SC.Registry.isActive(actor, captured.id)
            loanCalls = (loanCalls or 0) + 1
            loanActor = actor
        end,
    }
    restored, restoreReason = SC.Persistence.restoreAt(captured, square)
    check(restored ~= nil and restored == nativeActor, restoreReason or "missing restored native fitness")
    check(loanCalls == nil, "a fitness snapshot by itself does not identify a carried weight")
    captured.fitnessSnapshot = nil
    SC.Persistence.finishRestoredActor(restored, {
        id = captured.id,
        inventory = { preserveNativeIds = true },
    })
    SCBridge, SC.NativeWorkout = priorBridge, priorWorkout
    check(restored == loanActor and loanWasPublished,
        "borrowed workout equipment binds after registration even without a fitness snapshot")
    check(loanCalls == 1, "workout loan binds only once on restore")
end
check(restored ~= nil, restoreReason)
local restoredState = SC.Commands.peek(restored)
local restoredKeepsake, restoredDepth = SC.PersonalItems.find(restored, initialKeepsakeKey)
check(restoredKeepsake ~= nil and restoredDepth == 1 and restoredKeepsake:isFavorite()
    and restoredState.possessions.keepsake.status == "carried"
    and restoredState.possessions.keepsake.key == initialKeepsakeKey,
    "schema 2 restores the keepsake inside its original bag with marker and favourite state")
local function findType(inventory, itemType)
    for _, candidate in ipairs(inventory.items) do
        if candidate:getFullType() == itemType then return candidate end
        if candidate:getInventory() then
            local found = findType(candidate:getInventory(), itemType)
            if found then return found end
        end
    end
    return nil
end
local restoredBag = findType(restored.inventory, "Base.Bag_Schoolbag")
check(restored:getModData().LF_LootReturnPending == true and restored:getModData().LF_LootReturnRetryAt == 180000,
    "pending loot delivery survives reconstruction without persisting transient take-lists")
local reading = restored:getModData().SC_ReadingPages
check(reading and reading["Base.BookCarpentry1"] == 27
    and restored:getAlreadyReadPages("Base.BookCarpentry1") == 27
    and restored:getAlreadyReadPages("Base.BookMechanic1") == 8
    and restored:getAlreadyReadPages("Base.BookInvalid") == 0,
    "a reconstructed companion resumes the saved books on their exact stock pages")
local restoredBottle = findType(restored.inventory, "Base.WaterBottleFull")
local restoredWeapon = findType(restored.inventory, "Base.VarmintRifle")
local restoredJacket = findType(restored.inventory, "Base.Jacket_Police")
local restoredKnife = findType(restored.inventory, "Base.HuntingKnife")
check(restored:getModData().SC_ManualWeaponSerial == 7
    and restoredWeapon:getModData().SC_ManualEquipFor == record.id
    and restoredWeapon:getModData().SC_ManualEquipSerial == 7
    and restoredKnife:getModData().SC_ManualEquipSerial == 6,
    "actor reconstruction retains the active weapon pin and keeps the older pin invalid")
local restoredKey = findType(restored.inventory, "Base.Key1")
local restoredExactUses = findType(restored.inventory, "Base.TestUses")
local restoredMeal = findType(restored.inventory, "Base.TestMeal")
local restoredInactive = findType(restored.inventory, "Base.ActiveByDefault")
check(findType(restored.inventory, "Base.GeneratedOutfit") == nil
    and restoredBag and restoredBag:getModData().role == "medical"
    and restoredBag:getModData().nested.rank == 2,
    "restore removes generated outfit inventory and preserves nested item modData")
check(restored:getPrimaryHandItem() == restoredWeapon
    and restored:getSecondaryHandItem() == restoredWeapon
    and restored:getWornItem("Back") == restoredBag
    and restored:getWornItem("Jacket") == restoredJacket
    and restored:getAttachedItem("Belt Left") == restoredKnife,
    "restore reapplies exact hand, worn and attached equipment references")
check(restoredWeapon.condition == 4 and restoredWeapon.repairs == 2
    and math.abs(restoredWeapon.bloodLevel - 0.35) < 0.001
    and math.abs(restoredWeapon.dirtiness - 0.6) < 0.001
    and restoredWeapon.currentAmmo == 5 and restoredWeapon.containsClip == true
    and restoredWeapon.roundChambered == true and restoredWeapon.fireMode == "Single"
    and #restoredWeapon.weaponParts == 1
    and restoredWeapon.weaponParts[1]:getFullType() == "Base.x4Scope"
    and restoredWeapon.weaponParts[1]:getModData().zeroed == true,
    "weapon state and detached attachment items survive restore")
local restoredMagazine = findType(restored.inventory, "Base.556Clip")
check(restoredMagazine ~= nil and restoredMagazine.currentAmmo == 15,
    "a loaded spare magazine (not a HandWeapon) keeps its rounds across save/restore (LF-02)")
check(restoredBottle.uses == 3
    and math.abs(restoredBottle.age - 1.25) < 0.001 and restoredBottle.cooked == true
    and math.abs(restoredBottle.fluid:getAmount() - 0.9) < 0.001
    and math.abs(restoredBottle.fluid.values.Water - 0.7) < 0.001
    and math.abs(restoredBottle.fluid.values.Coffee - 0.2) < 0.001,
    "stack, food and exact mixed-fluid state survive restore")
local restoredDrainable = findType(restored.inventory, "Base.TestDrainable")
check(restoredDrainable and restoredDrainable.uses == 3
        and math.abs(restoredDrainable.currentUsesFloat - 0.35) < 0.001
        and math.abs(restoredDrainable.usedDelta - 0.65) < 0.001,
    "fractional currentUses is captured and restored only for DrainableComboItem")
check(restoredKey and restoredKey.keyId == 41277,
    "native key identity survives reconstruction instead of reverting to the script default")
local restoredNotebook = findType(restored.inventory, "Base.Notebook")
check(restoredNotebook and restoredNotebook:getName() == notebook:getName()
        and restoredNotebook:seePage(1) == notebook:seePage(1)
        and restoredNotebook:seePage(12) == notebook:seePage(12)
        and restoredNotebook:seePage(2) == nil and restoredNotebook:getLockedBy() == "Thor"
        and restoredExactUses:getName() == "Kept item label" and restoredExactUses:isCustomName(),
    "custom titles, sparse handwritten pages, line breaks and the notebook's owner survive restoration")
do
    local prior = restoredNotebook.pages[1]
    restoredNotebook.pages[1] = string.rep("x", 16385)
    local oversized, reason = SC.Persistence.captureRecord(SC.Registry.byId(record.id))
    restoredNotebook.pages[1] = prior
    check(not oversized and string.find(tostring(reason), "written page", 1, true),
        "oversized handwriting rejects capture instead of silently truncating the notebook")
end
check(restoredExactUses and restoredExactUses.uses == 1,
    "ordinary InventoryItem uses is not inflated through the non-inverse base currentUses setter")
check(restoredInactive and restoredInactive.activated == false,
    "saved false scalar values remain distinct from missing fields during restore")
check(restoredMeal and restoredMeal.uses == 1
        and math.abs(restoredMeal.baseHunger + 0.72) < 0.001
        and math.abs(restoredMeal.hungerChange + 0.25) < 0.001
        and math.abs(restoredMeal.thirstChange + 0.11) < 0.001
        and restoredMeal.boredomChange == -7 and restoredMeal.unhappyChange == -13
        and math.abs(restoredMeal.calories - 843.5) < 0.001
        and math.abs(restoredMeal.carbohydrates - 61.25) < 0.001
        and math.abs(restoredMeal.lipids - 24.5) < 0.001
        and math.abs(restoredMeal.proteins - 37.75) < 0.001
        and restoredMeal.poisonPower == 9 and restoredMeal.poisonDetection == 4
        and restoredMeal.useForPoison == 2 and restoredMeal.lastCookMinute == 18
        and restoredMeal.microwaved == false and restoredMeal.packaged == false
        and restoredMeal.dangerousUncooked == true
        and restoredMeal.removeNegativeWhenCooked == false,
    "partly consumed customized food retains raw portion, mood, thirst, nutrition, poison, cooking and boolean state")

do
    -- A Home receipt can leave the trunk before an ordinary save. Capture the
    -- whole member inventory under one local identity context, validate it, and
    -- reconstruct through the real restore transaction with the same native IDs.
    local priorExpedition, priorInstance = SC.Expedition, instanceItem
    local queries, pendingHome, failQuery = {}, true, false
    SC.Expedition = { pendingHomeInventory = function(id)
        queries[id] = (queries[id] or 0) + 1
        if id == captured.id and failQuery then error("injected pending Home query failure") end
        return id == captured.id and pendingHome
    end }
    local otherItem = makeItem("Base.OtherSaveItem")
    function otherItem:getID() error("ordinary inventory must not read native IDs") end
    local otherActor = makeActor(square, makeInventory({otherItem}))
    local other = SC.Registry.register(otherActor, {id="sc-home-save-unrelated",recruited=true,
        identity={forename="Other",surname="Fellow",gender="female"},state={order={current="stay"}}})
    local function hasNative(nodes)
        for _, node in ipairs(nodes or {}) do
            if node.nativeId ~= nil or hasNative(node.children) or hasNative(node.weaponParts) then return true end
        end
        return false
    end
    local function nativeMap(nodes, result)
        result = result or {}
        for _, node in ipairs(nodes or {}) do
            check(type(node.nativeId)=="number" and not result[node.nativeId],
                "exact Home inventory has one native identity for every root, bag child and weapon part")
            result[node.nativeId]=node.type
            nativeMap(node.children,result) nativeMap(node.weaponParts,result)
        end
        return result
    end
    local memberRecord = SC.Registry.byId(captured.id)
    local expectedCargoId = restoredKnife:getID()
    local exact, why = SC.Persistence.captureRecord(memberRecord)
    check(exact and exact.inventory.preserveNativeIds==true and queries[captured.id]==1,
        "pending Home ownership is queried once per record, not per inventory node: "..tostring(why))
    local expected = nativeMap(exact.inventory.roots)
    check(expected[expectedCargoId]==restoredKnife:getFullType(),
        "the already-carried Home receipt's exact native cargo ID enters the ordinary actor snapshot")
    local ordinary = SC.Persistence.captureRecord(other)
    check(ordinary and ordinary.inventory.preserveNativeIds==nil and not hasNative(ordinary.inventory.roots)
            and queries[other.id]==1,
        "a different actor's ordinary capture does not inherit the Home inventory context")
    local getCargoId = restoredKnife.getID
    restoredKnife.getID = function() error("injected exact native identity read failure") end
    check(SC.Persistence.captureRecord(memberRecord)==nil,
        "an unreadable carried Home cargo identity aborts capture instead of weakening exact restoration")
    restoredKnife.getID = getCargoId
    failQuery=true
    check(SC.Persistence.captureRecord(memberRecord)==nil,
        "a failed Home ownership query cannot silently create a legacy inventory snapshot")
    failQuery=false
    ordinary = SC.Persistence.captureRecord(other)
    check(ordinary and not hasNative(ordinary.inventory.roots),
        "identity read/query failures leave no exact-ID state behind for another actor")
    local nestedCapture
    restoredKnife.getID = function(item)
        nestedCapture=SC.Persistence.captureRecord(other)
        return getCargoId(item)
    end
    exact = SC.Persistence.captureRecord(memberRecord)
    restoredKnife.getID = getCargoId
    check(exact and exact.inventory.preserveNativeIds and nestedCapture
            and not hasNative(nestedCapture.inventory.roots),
        "a reentrant unrelated actor capture cannot inherit or erase the outer Home inventory identity context")
    local originalId = restoredKnife.nativeId
    restoredKnife.nativeId = restoredWeapon.nativeId
    check(SC.Persistence.captureRecord(memberRecord)==nil,
        "ambiguous duplicate native IDs abort the exact Home inventory capture")
    restoredKnife.nativeId = originalId
    SC.Commands.reset(restored)
    SC.Registry.unregister(restored)
    local retained, reason = SC.Persistence.retainForRecovery({id=exact.id,recruited=true,
        runtime={lastStableSnapshot=exact}})
    check(retained==true,"the real record validator accepts the complete ordinary Home delivery snapshot: "..tostring(reason))
    local factory = makeInventory()
    instanceItem = function(itemType)
        local value=factory:AddItem(itemType)
        factory:Remove(value)
        return value
    end
    restored, reason=SC.Persistence.restoreAt(exact,square)
    check(restored~=nil,"the real actor restore reconstructs a partially delivered Home inventory: "..tostring(reason))
    local after=SC.Persistence.captureRecord(SC.Registry.byId(exact.id))
    local actual=nativeMap(after.inventory.roots)
    local same=true
    for id,itemType in pairs(expected) do if actual[id]~=itemType then same=false end end
    for id,itemType in pairs(actual) do if expected[id]~=itemType then same=false end end
    check(same and findType(restored.inventory,"Base.HuntingKnife"):getID()==expectedCargoId,
        "ordinary save/validate/restore during Home pickup retains exact inventory and carried-receipt native IDs")
    pendingHome=false
    local completed=SC.Persistence.captureRecord(SC.Registry.byId(exact.id))
    check(completed and completed.inventory.preserveNativeIds==nil and not hasNative(completed.inventory.roots),
        "a completed Home delivery returns to ordinary inventory capture without altering legacy save semantics")
    SC.Expedition.pendingFuelInventory = function(id)
        if failQuery then error("injected Fuel ownership failure") end
        return id==captured.id
    end
    local fuelSnapshot=SC.Persistence.captureRecord(SC.Registry.byId(exact.id))
    check(fuelSnapshot and fuelSnapshot.inventory.preserveNativeIds==true
            and nativeMap(fuelSnapshot.inventory.roots)[expectedCargoId]==restoredKnife:getFullType(),
        "active or pending Fuel delivery captures exact native cargo IDs through the real inventory serializer")
    failQuery=true
    check(SC.Persistence.captureRecord(SC.Registry.byId(exact.id))==nil,
        "a failed Fuel ownership query cannot silently discard native cargo identities")
    failQuery=false
    ordinary=SC.Persistence.captureRecord(other)
    check(ordinary and ordinary.inventory.preserveNativeIds==nil and not hasNative(ordinary.inventory.roots),
        "Fuel identity scope does not leak to unrelated companions")
    local priorSort = SC.SortBatch
    SC.Expedition.pendingFuelInventory = nil
    SC.SortBatch = { pendingInventory = function(id) return id == exact.id end }
    local sortingSnapshot = SC.Persistence.captureRecord(SC.Registry.byId(exact.id))
    check(sortingSnapshot and sortingSnapshot.inventory.preserveNativeIds == true
            and nativeMap(sortingSnapshot.inventory.roots)[expectedCargoId] == restoredKnife:getFullType(),
        "a carried shelf receipt retains its exact inventory ID through ordinary capture")
    ordinary = SC.Persistence.captureRecord(other)
    check(ordinary and ordinary.inventory.preserveNativeIds == nil and not hasNative(ordinary.inventory.roots),
        "shelf cargo identity capture is scoped to the worker owning that receipt")
    local active = SC.BaseLife.active
    SC.BaseLife.active = function()
        return { jobs = { { type = "sort", target = {
            stockBatch = { owner = exact.id, ids = { expectedCargoId } },
        } } } }
    end
    SC.SortBatch = nil
    local batchUnavailable = SC.Persistence.captureRecord(SC.Registry.byId(exact.id))
    check(batchUnavailable and batchUnavailable.inventory.preserveNativeIds == true
            and nativeMap(batchUnavailable.inventory.roots)[expectedCargoId] == restoredKnife:getFullType(),
        "the saved shelf receipt preserves native IDs while its module is unavailable")
    ordinary = SC.Persistence.captureRecord(other)
    check(ordinary and ordinary.inventory.preserveNativeIds == nil and not hasNative(ordinary.inventory.roots),
        "an unavailable shelf owner only protects the inventory named by its receipt")
    SC.BaseLife.active = active
    SC.Commands.reset(restored)
    SC.Registry.unregister(restored)
    restored, reason = SC.Persistence.restoreAt(sortingSnapshot, square)
    check(restored and findType(restored.inventory, "Base.HuntingKnife"):getID() == expectedCargoId,
        "a reloaded sorter holds the original native identity: " .. tostring(reason))
    SC.SortBatch = priorSort
    SC.Commands.reset(otherActor)
    SC.Registry.unregister(otherActor)
    SC.Expedition,instanceItem=priorExpedition,priorInstance
end

SC.Commands.reset(restored)
SC.Registry.unregister(restored)
do
    local priorBridge, fitnessCalls = SCBridge, 0
    SCBridge = { restoreCompanionFitness = function() fitnessCalls = fitnessCalls + 1; return true end }
    captured.fitnessSnapshot = "LF1:42:not base64!"
    local malformed, malformedReason = SC.Persistence.restoreAt(captured, square)
    check(malformed ~= nil and fitnessCalls == 0,
        "a malformed fitness snapshot is never handed to the bridge: " .. tostring(malformedReason))
    captured.fitnessSnapshot, SCBridge = nil, priorBridge
    if malformed then SC.Commands.reset(malformed) SC.Registry.unregister(malformed) end
end
local compatibilityLocation = captured.inventory.equipment.worn[1].location
captured.inventory.equipment.worn[1].location = "eartop"
provider.rejectWornLocation = "eartop"
local compatible, compatibilityReason = SC.Persistence.restoreAt(captured, square)
local compatibilityItem = compatible and findType(
    compatible.inventory, "Base.Bag_Schoolbag") or nil
check(compatible ~= nil and compatibilityItem ~= nil
        and compatible:getWornItem("eartop") == nil,
    "obsolete saved body locations keep the exact item in inventory without aborting actor restore: "
        .. tostring(compatibilityReason))
if compatible ~= nil then
    SC.Commands.reset(compatible)
    SC.Registry.unregister(compatible)
end
provider.rejectWornLocation = nil
captured.inventory.equipment.worn[1].location = compatibilityLocation
provider.silentWornLocation = compatibilityLocation
local silentWear, silentWearReason = SC.Persistence.restoreAt(captured, square)
local unwornBag = silentWear and findType(silentWear.inventory,
    "Base.Bag_Schoolbag") or nil
check(silentWear ~= nil and unwornBag ~= nil
        and silentWear:getWornItem(compatibilityLocation) == nil,
    "a native worn setter that returns success without retaining the item is detected: "
        .. tostring(silentWearReason))
if silentWear then SC.Commands.reset(silentWear) SC.Registry.unregister(silentWear) end
provider.silentWornLocation = nil
provider.silentPrimary = true
local silentHand, silentHandReason = SC.Persistence.restoreAt(captured, square)
check(silentHand == nil and string.find(tostring(silentHandReason),
        "primary hand item could not be equipped", 1, true) ~= nil,
    "a native hand setter that does not retain the weapon fails verified restore")
provider.silentPrimary = nil
local verifiedCount = captured.inventory.count
captured.inventory.count = verifiedCount + 1
local rejected, rejectionReason = SC.Persistence.restoreAt(captured, square)
local rejectedActor = provider.spawned[#provider.spawned]
check(rejected == nil and string.find(tostring(rejectionReason), "count", 1, true) ~= nil
    and rejectedActor.owned == false,
    "incomplete inventory documents fail closed and roll back the native actor")
captured.inventory.count = verifiedCount
local function duplicateSavedEntry(source, id)
    local duplicate = {}
    for key, value in pairs(source) do duplicate[key] = value end
    duplicate.id, duplicate.children, duplicate.weaponParts = id, {}, {}
    return duplicate
end
captured.inventory.roots[#captured.inventory.roots + 1] = duplicateSavedEntry(
    captured.possessions.keepsake.nestedCarried, "i-duplicate-1")
captured.inventory.roots[#captured.inventory.roots + 1] = duplicateSavedEntry(
    captured.possessions.keepsake.nestedCarried, "i-duplicate-2")
captured.inventory.count = captured.inventory.count + 2
local deduplicated, duplicateReason = SC.Persistence.restoreAt(captured, square)
check(deduplicated ~= nil, duplicateReason)
local duplicateItem, duplicateDepth = SC.PersonalItems.find(deduplicated, initialKeepsakeKey)
local duplicateCount = duplicateItem and 1 or 0
check(duplicateCount == 1 and duplicateDepth == 1,
    "duplicate saved personal keys retain one verified item during restore")

SC.Commands.reset(deduplicated)
SC.Registry.unregister(deduplicated)
do
    -- Restoration may be followed by chunk unload before Runtime has observed
    -- one healthy frame. Exercise the real committed spawn/registry path, not
    -- a raw saved-coordinate fallback or an injected persistence anchor.
    local priorValidate, priorReveal, priorRecover = provider.validate, provider.reveal, provider.recover
    local priorGrid = SC.GameplayUtil.gridSquare
    local function loadedSquare(x, y)
        local value = { x = x, y = y, z = 0 }
        function value:getX() return self.x end
        function value:getY() return self.y end
        function value:getZ() return self.z end
        function value:getChunk() return self end
        function value:isSolid() return false end
        function value:isSolidTrans() return false end
        function value:TreatAsSolidFloor() return true end
        function value:isFree() return true end
        function value:isSafeToSpawn() return true end
        return value
    end
    function provider:validate(actor)
        return actor.anchorUnhealthy ~= true, "injected native health failure"
    end
    local actualSquare = loadedSquare(35, 45)
    local anchored, why = SC.Persistence.restoreAt(captured, actualSquare)
    local committed = SC.Registry.byId(captured.id)
    local anchor = committed and committed.runtime.lastStablePosition
    check(anchored ~= nil and committed.actor == anchored and SC.Registry.isActive(anchored, captured.id)
            and anchor and anchor.x == 35 and anchor.y == 45 and anchor.z == 0
            and anchor.x ~= captured.position.x and committed.runtime.lastStableSnapshot == nil,
        "committed restoration immediately anchors the actual healthy native square before a runtime/vitals pulse: " .. tostring(why))
    local inventory, spawned = anchored.inventory, #provider.spawned
    anchored.square = nil
    SC.GameplayUtil.gridSquare = function() return nil end
    local position, positionReason = SC.Persistence._capturePositionForTests(committed, anchored)
    local missing, missingReason = SC.Persistence.loadedRecoverySquare(committed)
    check(position and position.x == 35 and position.y == 45 and positionReason == "last_verified_position"
            and missing == nil and missingReason == "saved_square_unloaded"
            and SC.Registry.byId(captured.id).actor == anchored and anchored.inventory == inventory,
        "immediate unload preserves the verified anchor and same native actor while its chunk remains unavailable")
    local freshSquare = loadedSquare(35, 45)
    SC.GameplayUtil.gridSquare = function(x, y, z)
        if x == 35 and y == 45 and z == 0 then return freshSquare end
    end
    local recovery, recoveryReason = SC.Persistence.loadedRecoverySquare(committed)
    function provider:recover(actor, target)
        check(actor == anchored and target == freshSquare,
            "posted recovery reattaches only the original native actor at its freshly loaded verified square")
        actor.square = target
        return true
    end
    local recovered = recovery and SC.Actor.recover(anchored, recovery)
    check(recovered == true and recoveryReason == "last_verified_position" and anchored.square == freshSquare
            and SC.Registry.byId(captured.id).actor == anchored and anchored.inventory == inventory
            and #provider.spawned == spawned and SC.Registry.idOf(anchored) == captured.id,
        "posted recovery retains exact actor, inventory and stable identity without spawning a replacement")
    SC.Commands.reset(anchored)
    SC.Registry.unregister(anchored)

    function provider:reveal(actor) actor.anchorUnhealthy = true return true end
    local unhealthy = SC.Persistence.restoreAt(captured, actualSquare)
    local unhealthyRecord = SC.Registry.byId(captured.id)
    check(unhealthy ~= nil and unhealthyRecord.actor == unhealthy
            and unhealthyRecord.runtime.lastStablePosition == nil
            and select(2, SC.Persistence.loadedRecoverySquare(unhealthyRecord)) == "no_verified_position",
        "a native health failure after commit never promotes saved coordinates into a restoration anchor")
    SC.Commands.reset(unhealthy)
    SC.Registry.unregister(unhealthy)

    function provider:reveal(actor) actor.square = nil return true end
    local detached = SC.Persistence.restoreAt(captured, actualSquare)
    local detachedRecord = SC.Registry.byId(captured.id)
    check(detached ~= nil and detachedRecord.actor == detached
            and detachedRecord.runtime.lastStablePosition == nil
            and select(2, SC.Persistence.loadedRecoverySquare(detachedRecord)) == "no_verified_position",
        "a null native square after commit never receives an anchor even when the provider health probe succeeds")
    SC.Commands.reset(detached)
    SC.Registry.unregister(detached)
    provider.validate, provider.reveal, provider.recover = priorValidate, priorReveal, priorRecover
    SC.GameplayUtil.gridSquare = priorGrid
end
local deferredProvider = { testOnly = true, polls = 0 }
function deferredProvider:isActor(actor) return actor and actor.owned == true end
function deferredProvider:requestSpawn(spawnSquare)
    self.square = spawnSquare
    return 91
end
function deferredProvider:pollSpawn(request)
    check(request == 91, "persistence polls the matching deferred native request")
    self.polls = self.polls + 1
    if self.polls == 1 then return nil, "spawn_pending" end
    return makeActor(self.square)
end
function deferredProvider:cancelSpawn() return true end
function deferredProvider:remove(actor)
    actor.owned = false
    return true
end
check(SC.Actor._setProviderForTests(deferredProvider),
    "deferred persistence provider installed")
local deferredRestore, deferredReason, deferredTicket = SC.Persistence.restoreAt(captured, square)
check(deferredRestore == nil and deferredReason == "spawn_pending"
    and deferredTicket ~= nil and SC.Registry.byId(captured.id) == nil,
    "persistence retains a ticket without registering a half-built native actor")
local completedRestore, completedRecord = SC.Actor.pollSpawn(deferredTicket)
check(completedRestore ~= nil and completedRecord.id == captured.id
    and SC.Registry.byId(captured.id).actor == completedRestore,
    "persistence finalizes a deferred native actor through the normal restore transaction")
do
    -- A deferred native request commits on a later restorePulse, not in the
    -- original restoreAt call. That production completion path must anchor too.
    SC.Commands.reset(completedRestore)
    SC.Registry.unregister(completedRestore)
    check(SC.Persistence.reset() == true, "deferred anchor regression begins with no pending spawn ownership")
    local priorCell = getCell
    getCell = function()
        return { getGridSquare = function(_, x, y, z)
            if x == captured.position.x and y == captured.position.y and z == captured.position.z then return square end
        end }
    end
    deferredProvider.polls = 0
    local retained, why = SC.Persistence.retainForRecovery({ id = captured.id, recruited = true,
        runtime = { lastStableSnapshot = captured } })
    check(retained == true, "the exact validated snapshot enters the ordinary deferred restore queue: " .. tostring(why))
    SC.Persistence.restorePulse()
    check(SC.Persistence.pendingSnapshot()[captured.id].hasSpawnTicket == true
            and SC.Registry.byId(captured.id) == nil,
        "the first restore pulse retains its real uncommitted native request without seeding registry position")
    SC.Persistence.restorePulse()
    local committed = SC.Registry.byId(captured.id)
    local at = committed and committed.runtime.lastStablePosition
    check(committed and committed.actor and SC.Registry.isActive(committed.actor, captured.id)
            and at and at.x == square.x and at.y == square.y and at.z == square.z
            and not SC.Persistence.isPending(captured.id) and committed.runtime.lastStableSnapshot == nil,
        "later native-ticket completion seeds a verified restoration anchor before the first runtime/vitals pulse")
    getCell = priorCell
end

do
-- R2-01: durable orders (base_duty/work/faction_duty) and the overload permission
-- must survive the restore normalizer instead of collapsing to the default order.
local dutyActor = makeActor(square)
local dutyRecord = SC.Registry.register(dutyActor, {
    id = "sc-duty-restore", recruited = true,
    identity = { forename = "Dana", surname = "Ward", gender = "female" },
    state = { order = { current = "base_duty", allowOverload = true,
        returnOrder = "base_duty", workMode = "auto" } },
})
check(dutyRecord ~= nil and dutyRecord.order == "base_duty"
        and dutyRecord.allowOverload == true and dutyRecord.returnOrder == "base_duty",
    "the registry preserves base_duty, its return order, and the overload permission through normalization")
check(SC.Commands.restore(dutyActor, dutyRecord), "a base_duty command state restores")
local dutyCommand = SC.Commands.peek(dutyActor)
check(dutyCommand.order == "base_duty" and dutyCommand.allowOverload == true,
    "restored command state keeps base_duty and allowOverload instead of defaulting to follow")
SC.Registry.unregister(dutyActor)

local workActor = makeActor(square)
local workRecord = SC.Registry.register(workActor, {
    id = "sc-work-restore", recruited = true,
    identity = { forename = "Eli", surname = "Vance", gender = "male" },
    state = { order = { current = "work", allowOverload = false, returnOrder = "guard",
        workMode = "auto" } },
})
check(workRecord ~= nil and workRecord.order == "work"
        and workRecord.allowOverload == false and workRecord.returnOrder == "guard",
    "the registry preserves a work order, its guard return order, and overload=false")
SC.Registry.unregister(workActor)
end

do
-- R2-03: the guard/stay post (anchor) is a distinct fact from the actor position
-- and must survive restore. A freshly restored actor has no SC_Anchor* mod-data, so
-- the anchor is reconstructed from the saved order and re-mirrored on restore.
local guardActor = makeActor(square)
local guardRecord = SC.Registry.register(guardActor, {
    id = "sc-guard-anchor", recruited = true,
    identity = { forename = "Iris", surname = "Kane", gender = "female" },
    state = { order = {
        current = "guard", anchor = { x = 42, y = 17, z = 0 }, guardSide = { x = -1, y = 0 },
    } },
})
check(guardRecord ~= nil and type(guardRecord.state.order.anchor) == "table"
        and guardRecord.state.order.anchor.x == 42 and guardRecord.state.order.anchor.y == 17,
    "the registry preserves the guard anchor through normalization")
check(SC.Commands.restore(guardActor, guardRecord), "guard command state restores")
local guardCommand = SC.Commands.peek(guardActor)
check(type(guardCommand.anchor) == "table" and guardCommand.anchor.x == 42
        and guardCommand.anchor.y == 17,
    "restore reconstructs the guard post from the saved anchor, not the actor's current position")
check(guardCommand.guardSide and guardCommand.guardSide.x == -1 and guardCommand.guardSide.y == 0,
    "restoring a saved guard order keeps the chosen side of the door")
-- Round-trip: capture reads the anchor back from the mod-data writeStable mirrored.
local capturedGuard = SC.Persistence.captureRecord(guardRecord)
check(capturedGuard ~= nil and type(capturedGuard.order.anchor) == "table"
        and capturedGuard.order.anchor.x == 42 and capturedGuard.order.anchor.y == 17,
    "save capture stores the guard anchor from the actor's mod-data: " .. tostring(capturedGuard))
check(capturedGuard.order.guardSide and capturedGuard.order.guardSide.x == -1
        and capturedGuard.order.guardSide.y == 0,
    "capturing the restored guard order retains the same side")
SC.Registry.unregister(guardActor)
end

do
-- R2-06: a structured last-downtime fact must survive save/load with its fields
-- intact rather than becoming an opaque table-address string; a legacy plain
-- string is preserved.
local downtimeActor = makeActor(square)
local mediaLines = { "vhs-carpentry-line-1", "tv-cooking-line-2", {}, "", string.rep("x", 129) }
for index = 6, 2049 do mediaLines[index] = "media-" .. index end
local downtimeRecord = SC.Registry.register(downtimeActor, {
    id = "sc-downtime-record", recruited = true,
    identity = { forename = "Nia", surname = "Cole", gender = "female" },
    state = { downtime = {
        lastCompleted = { kind = "read", label = "Read a book", at = 1234 },
        mediaLines = mediaLines,
        nextPeeHour = 250.5, lastShowerHour = 244.25,
        smokingHabit = "former", nextSmokeHour = 251,
        drinkingHabit = "recovery", nextDrinkHour = 264,
        tinLoan = { itemId = "opener-1", sourceId = "shelf-1", stray = true },
    } },
})
check(downtimeRecord ~= nil and type(downtimeRecord.state.downtime.lastCompleted) == "table"
        and downtimeRecord.state.downtime.lastCompleted.kind == "read"
        and downtimeRecord.state.downtime.lastCompleted.label == "Read a book"
        and downtimeRecord.state.downtime.lastCompleted.at == 1234,
    "the registry preserves a structured last-downtime fact through normalization")
local capturedDowntime = SC.Persistence.captureRecord(downtimeRecord)
check(capturedDowntime ~= nil and type(capturedDowntime.downtime.lastCompleted) == "table"
        and capturedDowntime.downtime.lastCompleted.label == "Read a book"
        and capturedDowntime.downtime.lastCompleted.at == 1234,
    "save capture keeps the structured last-downtime fact instead of stringifying the table")
check(capturedDowntime.downtime.mediaLines[1] == "vhs-carpentry-line-1"
        and capturedDowntime.downtime.mediaLines[2] == "tv-cooking-line-2"
        and capturedDowntime.downtime.mediaLines[3] == "media-6"
        and #capturedDowntime.downtime.mediaLines == 2045
        and capturedDowntime.downtime.mediaLines[2045] == "media-2048",
    "save capture preserves valid learned lines and skips malformed or over-limit saved entries")
for _, field in ipairs({ "smokingHabit", "nextSmokeHour", "drinkingHabit", "nextDrinkHour" }) do
    check(capturedDowntime.downtime[field] == downtimeRecord.state.downtime[field],
        "save capture preserves " .. field)
end
check(capturedDowntime.downtime.nextPeeHour == 250.5
        and capturedDowntime.downtime.lastShowerHour == 244.25,
    "save capture keeps the companion's next break and last shower times")
local capturedLoan = capturedDowntime.downtime.tinLoan
check(capturedLoan ~= nil and capturedLoan.itemId == "opener-1" and capturedLoan.sourceId == "shelf-1"
        and capturedLoan.stray == nil,
    "save capture keeps which opener was borrowed and from which storage, and nothing else")
SC.Registry.unregister(downtimeActor)

local restoredActor = makeActor(square)
local restoredRecord = SC.Registry.register(restoredActor, {
    id = "sc-downtime-hygiene-restored", recruited = true,
    state = { downtime = capturedDowntime.downtime },
})
check(restoredRecord.state.downtime.nextPeeHour == 250.5
        and restoredRecord.state.downtime.lastShowerHour == 244.25,
    "the registry restores both hygiene times after save/load")
check(restoredRecord.state.downtime.tinLoan ~= nil
        and restoredRecord.state.downtime.tinLoan.itemId == "opener-1"
        and restoredRecord.state.downtime.tinLoan.sourceId == "shelf-1",
    "the registry restores a borrowed opener after save/load")
SC.Registry.unregister(restoredActor)
for _, damaged in ipairs({ true, { itemId = "opener-1" }, { sourceId = "shelf-1" },
    { itemId = "", sourceId = "shelf-1" }, { itemId = 7, sourceId = "shelf-1" },
    { itemId = string.rep("x", 129), sourceId = "shelf-1" } }) do
    local damagedActor = makeActor(square)
    local damagedRecord = SC.Registry.register(damagedActor, {
        id = "sc-downtime-damaged-loan", recruited = true, state = { downtime = { tinLoan = damaged } },
    })
    check(damagedRecord ~= nil and damagedRecord.state.downtime.tinLoan == nil,
        "a damaged loan is dropped and the companion still loads")
    SC.Registry.unregister(damagedActor)
end

local legacyActor = makeActor(square)
local legacyRecord = SC.Registry.register(legacyActor, {
    id = "sc-downtime-legacy", recruited = true,
    identity = { forename = "Omar", surname = "Diaz", gender = "male" },
    state = { downtime = { lastCompleted = "Rested" } },
})
check(legacyRecord ~= nil and legacyRecord.state.downtime.lastCompleted == "Rested",
    "the registry preserves a legacy plain-string last-downtime value")
SC.Registry.unregister(legacyActor)
end

do
-- A trade item can be detached from both inventories when a native mutation
-- throws. Its standalone recovery snapshot must preserve the same mutable state
-- and add exactly one root without clearing the owner's existing inventory.
local retained = makeItem("Base.TradeRecoveryTool", {
    condition = 3, favorite = true, repairs = 2,
    modData = { LF_TradeRecoveryId = "lf-trade:test:1", note = "intact" },
})
local detached, detachedReason = SC.Persistence.captureDetachedItem(retained)
check(detached ~= nil and detached.count == 1
        and detached.roots[1].modData.LF_TradeRecoveryId == "lf-trade:test:1",
    "detached trade capture uses a complete standalone inventory tree: "
        .. tostring(detachedReason))
local recoveryOwner = makeActor(square, makeInventory({ makeItem("Base.ExistingItem") }))
local restoredDetached, restoreReason = SC.Persistence.restoreDetachedItem(
    recoveryOwner, detached)
check(restoredDetached ~= nil and #recoveryOwner.inventory.items == 2
        and restoredDetached:getFullType() == "Base.TradeRecoveryTool"
        and restoredDetached.condition == 3 and restoredDetached.favorite == true
        and restoredDetached.repairs == 2
        and restoredDetached.modData.note == "intact",
    "detached trade restore adds exactly one item and preserves mutable state: "
        .. tostring(restoreReason))
local invalidDetached = SC.Persistence.validateDetachedItem({
    schema = 2, complete = true, count = 0, roots = {},
    equipment = { worn = {}, attached = {} },
})
check(invalidDetached == nil,
    "detached trade validation rejects envelopes without exactly one root")
end

do
local livePayload = "241:" .. string.rep("A", 20000)
local corpsePayload = "241:" .. string.rep("B", 1800)
local reencodedLivePayload = "241:" .. string.rep("C", 20000)
local animalState = { kind = "rabdoe", breed = "swamp" }
local corpseState = { kind = "rabbuck", breed = "appalachian", parts = 10 }
local function animalItem(kind, state, payload, id, metadata)
    local item = makeItem(kind, { nativeId = id, modData = metadata })
    function item:getAnimal() return kind == "Base.Animal" and state or nil end
    function item:getByteData() return kind == "Base.CorpseAnimal" and state or nil end
    function item:getWorldItem() return nil end
    item.payload = payload
    return item
end

local oldBridge = SCBridge
SCBridge = SCBridge or {}
local originalPack, originalUnpack = SCBridge.packTerminalItem, SCBridge.unpackTerminalItem
SCBridge.packTerminalItem = function(item)
    for _ in pairs(item:getModData()) do error("item metadata entered the native payload") end
    return item.payload
end
SCBridge.unpackTerminalItem = function(payload)
    if payload == livePayload then
        return animalItem("Base.Animal", animalState, reencodedLivePayload, 112, { nativeBookkeeping = true })
    end
    if payload == corpsePayload then
        local decoded = animalItem("Base.CorpseAnimal", corpseState, payload, 113)
        function decoded:setName() error("stock corpse title is derived from its body") end
        return decoded
    end
end

local live = animalItem("Base.Animal", animalState, livePayload, 112, { note = "exact" })
local corpse = animalItem("Base.CorpseAnimal", corpseState, corpsePayload, 113)
live:setFavorite(true)
corpse.customTitle, corpse.customNameFlag = "Native rabbit title", true
local liveSaved = assert(SC.Persistence.captureDetachedItem(live))
local corpseSaved = assert(SC.Persistence.captureDetachedItem(corpse))
check(#liveSaved.roots[1].nativeAnimal == 2 and #liveSaved.roots[1].nativeAnimal[1] == 16384
    and live:getModData().note == "exact", "large native payload is chunked without changing the source item")
local owner = makeActor(square, makeInventory())
local restoredLive = assert(SC.Persistence.restoreDetachedItem(owner, liveSaved, "native-animal-recovery"))
local restoredCorpse = assert(SC.Persistence.restoreDetachedItem(owner, corpseSaved))
check(restoredLive:getAnimal() == animalState and restoredCorpse:getByteData() == corpseState
    and restoredLive:getID() == live:getID() and restoredCorpse:getID() == corpse:getID()
    and restoredLive:isFavorite() == true
    and restoredLive:getModData().LF_TradeRecoveryState == "verified"
    and restoredLive:getModData().nativeBookkeeping == true
    and restoredLive:getModData().note == "exact",
    "native animal and corpse restore the exact item state and honor the recovery verification ledger")
check(not SC.Persistence.verifyDetachedItem(restoredLive, liveSaved),
    "unproven recapture remains strict even when native decode canonicalizes the same item's payload")

local exact = assert(SC.Persistence.validateDetachedItem(liveSaved))
exact.preserveNativeIds, exact.roots[1].nativeId = true, 112
local exactOwner = makeActor(square, makeInventory())
check(SC.Persistence._applyInventoryForTests(exactOwner, exact)
    and exactOwner.inventory.items[1]:getID() == 112,
    "ordinary exact-ID restoration keeps the embedded native item's matching identity")
exact.roots[1].nativeId = 119
check(not SC.Persistence._applyInventoryForTests(exactOwner, exact) and #exactOwner.inventory.items == 1
    and exactOwner.inventory.items[1]:getID() == 112,
    "exact-ID restoration refuses a conflicting embedded ID before clearing the inventory")
exact.roots[1].nativeId = nil
check(not SC.Persistence._applyInventoryForTests(exactOwner, exact)
    and #exactOwner.inventory.items == 1 and exactOwner.inventory.items[1]:getID() == 112,
    "embedded identity cannot stand in for a missing exact snapshot ID")

local duplicate = assert(SC.Persistence.validateDetachedItem(liveSaved))
duplicate.count = 2
duplicate.roots[2] = assert(SC.Persistence.validateDetachedItem(liveSaved)).roots[1]
duplicate.roots[2].id = "other-saved-root"
check(not SC.Persistence._applyInventoryForTests(exactOwner, duplicate)
    and #exactOwner.inventory.items == 1 and exactOwner.inventory.items[1]:getID() == 112,
    "ordinary snapshot validation rejects two distinct inventory nodes with the same native animal ID")

local bad = assert(SC.Persistence.validateDetachedItem(liveSaved))
bad.roots[1].nativeAnimal = corpseSaved.roots[1].nativeAnimal
check(not SC.Persistence.restoreDetachedItem(owner, bad) and #owner.inventory.items == 2,
    "a well-encoded native payload is rejected when it decodes to the wrong item type")
bad.roots[1].nativeAnimal = { [2] = livePayload }
check(not SC.Persistence.restoreDetachedItem(owner, bad) and #owner.inventory.items == 2,
    "malformed chunks fail before any inventory mutation")
bad.roots[1].nativeAnimal = { "241:AA=A" }
check(not SC.Persistence.restoreDetachedItem(owner, bad) and #owner.inventory.items == 2,
    "malformed base64 fails before any inventory mutation")

local originalAdd = owner.inventory.AddItem
function owner.inventory:AddItem(item)
    originalAdd(self, item)
    error("injected mutation after decoded item insertion")
end
local verified, _, unmatched, _, cleaned = SC.Persistence.restoreDetachedItem(
    owner, liveSaved, "native-animal-failed-insert")
check(not verified and unmatched == nil and cleaned and #owner.inventory.items == 2,
    "decoded insertion failures remove only the exact artifact journaled by that attempt")
owner.inventory.AddItem = originalAdd

local empty = animalItem("Base.Animal", nil, nil, 114)
local emptySaved = assert(SC.Persistence.captureDetachedItem(empty))
check(emptySaved.roots[1].nativeAnimal == nil and SC.Persistence.validateDetachedItem(emptySaved),
    "legacy animal shells remain representable without creating a new animal")
emptySaved.equipment.primary, emptySaved.equipment.secondary = emptySaved.roots[1].id, emptySaved.roots[1].id
local function rejectShell(actor, item)
    if item and item:getFullType() == "Base.Animal" and not item:getAnimal() then
        error("native hands reject an animal with no payload")
    end
    return item
end
function exactOwner:setPrimaryHandItem(item) self.primary = rejectShell(self, item) end
function exactOwner:setSecondaryHandItem(item) self.secondary = rejectShell(self, item) end
local inventoryOkay, oldContext = SC.Persistence._applyInventoryForTests(exactOwner, emptySaved)
local archive = inventoryOkay and oldContext.snapshot.quarantinedAnimals
check(inventoryOkay and #exactOwner.inventory.items == 0 and archive and #archive == 1
    and archive[1].id == emptySaved.roots[1].id and archive[1].condition == emptySaved.roots[1].condition
    and exactOwner:getPrimaryHandItem() == nil and exactOwner:getSecondaryHandItem() == nil,
    "a legacy hand animal is archived once without creating an unsafe native shell")
local coldOkay, coldContext = SC.Persistence._applyInventoryForTests(exactOwner, oldContext.snapshot)
check(coldOkay and #coldContext.snapshot.quarantinedAnimals == 1 and #exactOwner.inventory.items == 0,
    "a cold re-open keeps the quarantined node once without trying either hand")
check(not SC.Persistence.restoreDetachedItem(owner, emptySaved) and #owner.inventory.items == 2,
    "a legacy detached shell cannot be exposed to a player or physical container")

liveSaved.equipment.primary = liveSaved.roots[1].id
check(SC.Persistence._applyInventoryForTests(exactOwner, liveSaved)
    and exactOwner:getPrimaryHandItem() == exactOwner.inventory.items[1]
    and exactOwner:getPrimaryHandItem():getAnimal() == animalState,
    "a healthy native animal is still equipped with its original payload")
SCBridge.packTerminalItem, SCBridge.unpackTerminalItem = originalPack, originalUnpack
SCBridge = oldBridge
end

do
    local previousTime = getGameTime
    local worldHour = 100
    getGameTime = function() return { getWorldAgeHours = function() return worldHour end } end
    local prisoner = makeActor(square)
    local id = "sc-bandit-prisoner-persistence"
    local record = assert(SC.Registry.register(prisoner, {
        id = id, recruited = false, factionId = "bandit-camp-fixture", factionRole = "leader",
        identity = { forename = "Lou", surname = "Grier", gender = "male" },
    }))
    check(SC.Commands.restore(prisoner, record), "bandit candidate restores its original faction state")
    local refused = SC.Commands.releaseBanditPrisoner(prisoner, "wrong-camp", "leader", { takenHour = 100 })
    check(not refused and record.factionId == "bandit-camp-fixture" and not record.formerBandit,
        "prisoner transition rejects a stale faction identity")
    check(SC.Commands.releaseBanditPrisoner(prisoner, "bandit-camp-fixture", "leader", { takenHour = 100 })
        and not record.factionId and record.recruited == false and record.order == "stay",
        "real command transaction preserves the neutral as a posted prisoner")
    local inviteOkay, waitReason = SC.Commands.conversation(id, "recruit", nil)
    check(not inviteOkay and waitReason == "bandit_prisoner_needs_time" and not record.recruited,
        "ordinary conversation cannot recruit the prisoner before twelve hours")
    local saveStore = SC_TEST_SET_WORLD_STORE({})
    local savePlayer = { getModData = function() return saveStore end }
    local savedOkay, saveWhy = SC.Persistence.save(savePlayer)
    check(savedOkay, "unrecruited prisoner must be captured by ordinary save: " .. tostring(saveWhy))
    local saved = saveStore.document.companions[id]
    check(saved and saved.recruited == false and saved.factionId == nil
        and saved.formerBandit and saved.formerBandit.takenHour == 100
        and saved.order.current == "stay" and not saveStore.document.factionActors[id],
        "ordinary companion bucket owns the neutral prisoner and its exact clock")
    check(SC.Actor.remove(prisoner), "pre-reload prisoner actor cleanup verified")
    saveStore.document.companions = { [id] = saved }
    saveStore.document.factionActors = {}
    local imported = SC.Persistence.restore(savePlayer)
    local nativeRestored = SC.Registry.byId(id)
    check(imported and (nativeRestored or SC.Persistence.isPending(id)),
        "normal document import accepts the former-bandit record without a faction")
    local restored, reason
    if nativeRestored then
        restored = nativeRestored.actor
    else
        SC.Persistence.reset()
        restored, reason = SC.Persistence.restoreAt(saved, square)
    end
    check(restored and restored ~= prisoner, "native prisoner restore: " .. tostring(reason))
    local restoredRecord = SC.Registry.byId(id)
    local restoredCommands = SC.Commands.peek(restored)
    check(restoredRecord and restoredRecord.actor == restored and not restoredRecord.recruited
        and restoredCommands.formerBandit and restoredCommands.formerBandit.takenHour == 100 and restoredCommands.order == "stay",
        "reload preserves the same prisoner identity, order and recruitment clock")
    worldHour = 112
    local previousScavenge = SC.Config._setForTests("defaultScavenge", false)
    local recruited = SC.Commands.conversation(id, "recruit", nil)
    SC.Config._setForTests("defaultScavenge", previousScavenge)
    local joinedCommands = SC.Commands.peek(restored)
    check(recruited and restoredRecord.recruited and joinedCommands.formerBandit.joined == true,
        "ordinary recruiting now succeeds and leaves durable former-bandit provenance")
    check(joinedCommands.scavenge == false, "new recruit honors the disabled scavenge default")
    getGameTime = previousTime
end


do
    local previousTime = getGameTime
    local worldHour = 500
    getGameTime = function() return { getWorldAgeHours = function() return worldHour end } end
    local refugee, ordinary = makeActor(square), makeActor(square)
    local id, groupId = "sc-household-refugee-persistence", "faction-household-7-1"
    local ordinaryId = "sc-ordinary-neutral-persistence"
    local record = assert(SC.Registry.register(refugee, {
        id = id, recruited = false, factionId = groupId, factionRole = "watch",
        identity = { forename = "Martha", surname = "Byers", gender = "female" },
    }))
    local ordinaryRecord = assert(SC.Registry.register(ordinary, {
        id = ordinaryId, recruited = false,
        identity = { forename = "Jan", surname = "Ellis", gender = "male" },
    }))
    check(SC.Commands.restore(refugee, record), "household member loads as an ordinary faction resident")
    check(not SC.Commands.releaseHouseholdRefugee(refugee, "wrong-household", "watch")
        and not record.householdRefugee, "rejected gate transition does not stamp a refugee")
    check(SC.Commands.releaseHouseholdRefugee(refugee, groupId, "watch")
        and record.householdRefugee == true and refugee:getModData().SC_HouseholdRefugee == true
        and record.factionId == nil and record.recruited == false and record.order == "stay",
        "gate transition persists neutral shelter provenance without recruiting the actor")
    check(record.refugeeLeaveHour == 572 and refugee:getModData().SC_RefugeeLeaveHour == 572,
        "a refugee arriving at hour 500 is due to move on three days later")
    check(not SC.Persistence.isPersistentRecord(ordinaryRecord),
        "an ordinary neutral does not get the refugee's save eligibility")
    local store = SC_TEST_SET_WORLD_STORE({})
    local savePlayer = { getModData = function() return store end }
    local savedOkay, saveWhy = SC.Persistence.save(savePlayer)
    check(savedOkay, "refugee is saved on the normal entry point: " .. tostring(saveWhy))
    local saved = store.document.companions[id]
    check(saved and saved.householdRefugee == true and saved.refugeeLeaveHour == 572 and saved.order.current == "stay"
        and not store.document.companions[ordinaryId] and not store.document.factionActors[id],
        "only the refugee is saved as an exact neutral in the companion bucket")

    check(SC.Actor.remove(refugee), "pre-reload refugee actor cleanup verified")
    store.document.companions = { [id] = saved }
    store.document.factionActors = {}
    local imported, importReason = SC.Persistence.restore(savePlayer)
    local nativeRestored = SC.Registry.byId(id)
    check(imported and (nativeRestored or SC.Persistence.isPending(id)),
        "normal import accepts the house refugee without an active household: " .. tostring(importReason))
    local restored, reason
    if nativeRestored then restored = nativeRestored.actor
    else
        SC.Persistence.reset()
        restored, reason = SC.Persistence.restoreAt(saved, square)
    end
    check(restored and restored ~= refugee, "native refugee restore: " .. tostring(reason))
    local same = assert(SC.Registry.byId(id))
    local commands = SC.Commands.peek(restored)
    check(same.actor == restored and same.householdRefugee == true
        and commands.householdRefugee == true and commands.order == "stay"
        and same.factionId == nil and same.recruited == false,
        "cold restore preserves exact refugee ID, neutral commands and saved gate anchor")
    check(same.refugeeLeaveHour == 572 and commands.refugeeLeaveHour == 572,
        "the leaving hour survives a save and reload")
    worldHour = 530
    local sent, sentReason = SC.Commands.issue(id, "send_away", nil)
    check(sent and sentReason == "household_refugee_sent_away" and same.refugeeLeaveHour == 530
        and SC.Commands.peek(restored).refugeeLeaveHour == 530
        and restored:getModData().SC_RefugeeLeaveHour == 530,
        "sending a refugee away makes them leave now, and that is saved")
    local again, againReason = SC.Commands.issue(id, "send_away", nil)
    check(again and againReason == "household_refugee_already_leaving" and same.refugeeLeaveHour == 530,
        "sending away twice changes nothing")
    local refused, refusedReason = SC.Commands.issue(id, "follow", nil)
    check(not refused and refusedReason == "not_recruited", "a refugee still takes no companion orders")
    local recruitment, orders = {}, {}
    SC.Lifecycle.on("companion.recruited", "event-command-fixture", function(event)
        recruitment[#recruitment + 1] = { payload = event, recruited = same.recruited }
    end)
    SC.Lifecycle.on("order.changed", "event-command-fixture", function(event)
        orders[#orders + 1] = event
    end)
    check(SC.Commands.conversation(id, "recruit", nil) and same.recruited
        and not same.householdRefugee and not restored:getModData().SC_HouseholdRefugee,
        "ordinary recruitment succeeds immediately and clears temporary refugee eligibility")
    check(#recruitment == 1 and recruitment[1].payload.companion == id and recruitment[1].recruited
        and type(recruitment[1].payload.at) == "number",
        "ordinary recruit notifies once and only after the companion joins")
    check(#orders == 1 and orders[1].companion == id and orders[1].order == "follow"
        and orders[1].previous == "stay" and orders[1].serial == SC.Commands.peek(restored).commandSerial,
        "the committed command publishes its actual previous order and serial")
    check(SC.Commands.conversation(id, "recruit", nil) and #recruitment == 1 and #orders == 1,
        "duplicate recruitment publishes no new event")
    check(not same.refugeeLeaveHour and not SC.Commands.peek(restored).refugeeLeaveHour
        and not restored:getModData().SC_RefugeeLeaveHour,
        "someone who joins no longer has a day to leave")
    local sentRecruit = SC.Commands.issue(id, "send_away", nil)
    check(not sentRecruit and same.recruited and #orders == 1,
        "a refused order does not publish a change")

    -- Each layer drops a bad leaving hour on its own: the save validator
    -- and the registry.
    local probe = {}
    for key, value in pairs(saved) do probe[key] = value end
    probe.id, probe.refugeeLeaveHour = "sc-household-refugee-validator", -3
    local cleaned = SC.Persistence._validateRecordForTests(probe.id, probe)
    check(cleaned and cleaned.householdRefugee == true and cleaned.refugeeLeaveHour == nil,
        "the save validator drops a negative leaving hour and keeps the refugee")
    probe.refugeeLeaveHour = 610
    cleaned = SC.Persistence._validateRecordForTests(probe.id, probe)
    check(cleaned and cleaned.refugeeLeaveHour == 610, "the save validator keeps a good leaving hour")
    local registered = assert(SC.Registry.register(makeActor(square), {
        id = "sc-household-refugee-registry", recruited = false, householdRefugee = true,
        refugeeLeaveHour = -3, identity = { forename = "Ada", surname = "Byers", gender = "female" },
    }))
    check(registered.householdRefugee == true and registered.refugeeLeaveHour == nil,
        "registration drops a negative leaving hour")

    -- A bad saved leaving hour is dropped; the refugee itself still loads.
    local badId = "sc-household-refugee-bad-hour"
    local bad = {}
    for key, value in pairs(saved) do bad[key] = value end
    bad.id, bad.refugeeLeaveHour = badId, -3
    SC.Persistence.reset()
    local badActor, badReason = SC.Persistence.restoreAt(bad, square)
    local badRecord = SC.Registry.byId(badId)
    check(badActor and badRecord and badRecord.householdRefugee == true and badRecord.refugeeLeaveHour == nil,
        "a bad saved leaving hour is dropped and the refugee still loads: " .. tostring(badReason))
    getGameTime = previousTime
end

-- Add-on API escorts: an add-on's stranger follows on trial, takes no orders,
-- saves with the escort, and becomes a stranger holding the spot at the end.
do
    local previousTime = getGameTime
    local worldHour = 600
    getGameTime = function() return { getWorldAgeHours = function() return worldHour end } end
    local escorted = makeActor(square)
    local id = "sc-escort-persistence"
    local record = assert(SC.Registry.register(escorted, {
        id = id, recruited = false, source = "test.escort", key = "escorted-ann", personStayUntil = 610,
        identity = { forename = "Ann", surname = "Moss", gender = "female" },
    }))
    check(SC.Commands.restore(escorted, record), "an add-on's stranger loads with neutral commands")
    local begun, beginReason = SC.Commands.beginEscort(escorted, nil)
    local commands = SC.Commands.peek(escorted)
    check(begun and record.recruited == true and commands.recruited == true and commands.order == "follow"
        and commands.rideWithPlayer == true and record.factionId == nil and record.personStayUntil == 610,
        "an escort makes the stranger a following companion on trial: " .. tostring(beginReason))
    check(not SC.Commands.beginEscort(escorted, nil), "a second trial start is refused")
    local receipt = SC.PeopleEscort.copySaved({ source = "test.escort", key = "escorted-ann",
        handle = "lf-escort:1:1", at = { x = 25, y = 30, z = 0 }, radius = 4, untilHour = 612,
        stayHours = 6, phase = "escort" }, "test.escort", "escorted-ann")
    check(receipt and SC.PeopleEscort.bindRestored(record, receipt), "the escort holds the person")
    local refused, refusedReason = SC.Commands.issue(id, "stay", nil)
    check(not refused and refusedReason == "person_escorted" and SC.Commands.peek(escorted).order == "follow",
        "the escorted person takes no orders")
    local dismissed, dismissReason = SC.Commands.issue(id, "dismiss", nil)
    check(not dismissed and dismissReason == "person_escorted" and record.recruited == true,
        "and cannot be dismissed")
    check(select(2, SC.BaseLife.assign(id, "generalist", false)) == "person_escorted", "and takes no camp job")

    local store = SC_TEST_SET_WORLD_STORE({})
    local savePlayer = { getModData = function() return store end }
    local savedOkay, saveWhy = SC.Persistence.save(savePlayer)
    check(savedOkay, "the escort saves: " .. tostring(saveWhy))
    local saved = store.document.companions[id]
    check(saved and saved.recruited == true and saved.source == "test.escort" and saved.key == "escorted-ann"
        and saved.personStayUntil == 610 and type(saved.escort) == "table"
        and saved.escort.handle == "lf-escort:1:1" and saved.escort.radius == 4
        and saved.escort.stayHours == 6 and saved.escort.untilHour == 612 and saved.escort.phase == "escort",
        "the saved person carries the escort")

    check(SC.Actor.remove(escorted), "pre-reload escort actor cleanup verified")
    SC.PeopleEscort.reset()
    store.document.companions = { [id] = saved }
    store.document.factionActors = {}
    local imported, importReason = SC.Persistence.restore(savePlayer)
    local held, heldId = SC.Persistence.pendingHold("escort", "test.escort", "lf-escort:1:1")
    check(SC.Registry.byId(id) == nil and heldId == id and held.phase == "escort"
        and SC.Persistence.pendingHold("escort", "test.other", "lf-escort:1:1") == nil
        and SC.Persistence.pendingHold("standoff", "test.escort", "lf-escort:1:1") == nil
        and SC.PeopleEscort.status("test.escort", "lf-escort:1:1") == "pending",
        "the escort reads pending while the person is still loading")
    -- Branch the pending world, then return to the untouched save below.
    local function stopWhileLoading()
        local P, owner, handle = SC.Persistence, "test.escort", "lf-escort:1:1"
        local requested, _, job = P.requestScheduledSave(savePlayer)
        check(requested and P.isScheduledSavePending(job), "a capture is in flight before stopping")
        check(not SC.PeopleEscort.stop("test.other", handle) and P.isScheduledSavePending(job),
            "another owner cannot change the saved escort or its pending capture")
        check(SC.PeopleEscort.stop(owner, handle) and not P.isScheduledSavePending(job),
            "stopping cancels any capture of the pre-stop state")
        for index = 1, 32 do SC.AddonEndings.remember(owner, "lf-escort:2:" .. index, "arrived") end
        local pending = P.pendingHold("escort", owner, handle)
        check(SC.AddonEndings.get(owner, handle) == nil and held.phase == "escort"
            and pending.phase == "release" and pending.outcome == "interrupted" and pending.reason == "escort_stopped"
            and not SC.PeopleEscort.stop(owner, handle), "even after eviction a pending stop cannot repeat")
        local ok, document = P.save(savePlayer)
        local stopped = ok and document.companions[id]
        check(stopped and stopped.escort.phase == "release" and stopped.escort.reason == "escort_stopped"
            and stopped.escort.outcome == "interrupted" and saved.escort.phase == "escort",
            "saving before activation preserves the stop and leaves the old document alone")
        P.reset()
        SC.AddonEndings.reset()
        local clean = assert(P._validateRecordForTests(id, stopped))
        local actor = assert(P.restoreAt(clean, square))
        SC.PeopleEscort.pulse()
        check(not SC.PeopleEscort.isEscorted(SC.Registry.byId(id)) and SC.Registry.byId(id).recruited == false
            and SC.Registry.byId(id).personStayUntil == worldHour + 6,
            "activation releases the person as a stranger without relying on the endings list")
        assert(SC.Actor.remove(actor))
        SC.PeopleEscort.reset()
    end
    stopWhileLoading()
    local nativeRestored = SC.Registry.byId(id)
    local restored, reason
    if nativeRestored then restored = nativeRestored.actor
    else
        SC.Persistence.reset()
        restored, reason = SC.Persistence.restoreAt(saved, square)
    end
    check(imported and restored and restored ~= escorted,
        "the escorted person loads: " .. tostring(importReason) .. " " .. tostring(reason))
    local same = assert(SC.Registry.byId(id))
    check(same.recruited == true and SC.PeopleEscort.isEscorted(same)
        and SC.PeopleEscort.status("test.escort", "lf-escort:1:1") == "pending",
        "the escort goes on after loading")

    local ended, endReason = SC.Commands.endEscort(restored)
    local after = SC.Commands.peek(restored)
    check(ended and same.recruited == false and after.recruited == false and after.order == "stay"
        and type(after.anchor) == "table" and after.rideWithPlayer == false and same.factionId == nil
        and same.personStayUntil == 610,
        "the end makes them a stranger holding the spot: " .. tostring(endReason))
    check(not SC.Commands.endEscort(restored), "a second end is refused")
    SC.PeopleEscort.reset()
    getGameTime = previousTime
end

-- A finished walk survives an expired ordinary stay, including the
-- pending snapshot and the native actor's second capture after reload.
do
    local previous = SC.PeopleStrangers
    local id = "sc-visitor-post"
    SC.PeopleStrangers = { is = function(candidate) return candidate.id == id end }
    local visitor = makeActor(square)
    local at = { x = 25, y = 30, z = 0 }
    local record = assert(SC.Registry.register(visitor, {
        id = id, recruited = false, source = "test.post", key = "visitor", personStayUntil = 0,
        personPost = at, identity = { forename = "Ed", surname = "Moss", gender = "male" },
    }))
    at.x = 99
    check(record.personPost and record.personPost.x == 25 and SC.Commands.restore(visitor, record),
        "registered visitor owns the completed tile")
    local P = SC.Persistence
    local saved = assert(P.captureRecord(record))
    check(saved.personPost and saved.personPost.x == 25 and saved.personPost ~= record.personPost
        and saved.personStayUntil == 0, "saved post is detached and keeps visitor provenance")
    local post = saved.personPost
    for _, bad in ipairs({ false, { x = 25, y = 30 }, { x = 25, y = 1.5, z = 0 },
        { x = 25, y = 30, z = 32 }, { x = 25, y = 30, z = 0, handle = "unfinished" } }) do
        saved.personPost = bad
        check(not P._validateRecordForTests(id, saved), "a malformed visitor post cannot load")
    end
    saved.personPost, saved.personLeaving = post, true
    check(not P._validateRecordForTests(id, saved), "an accepted departure cannot keep a post")
    saved.personLeaving = nil
    assert(SC.Actor.remove(visitor))
    P.reset()
    local pending = assert(P._validateRecordForTests(id, saved))
    post.x = 98
    check(pending.personPost.x == 25 and pending.personPost.y == 30, "pending visitor retains own post")
    local restored = assert(P.restoreAt(pending, square))
    local same = SC.Registry.byId(id)
    check(same and same.actor == restored and restored ~= visitor and not same.recruited and same.personPost
        and same.personPost.x == 25 and same.personStayUntil == 0, "new actor carries the completed post")
    local again = assert(P.captureRecord(same))
    check(again.personPost and again.personPost.y == 30 and again.personPost.z == 0, "visitor can save again")
    assert(SC.Actor.remove(restored))
    SC.PeopleStrangers = previous
end

-- lf.people.leave: a stranger walking away saves and loads still
-- leaving, so a reload never brings them back to stay. This group does not
-- load SCPeopleStrangers; a stand-in says which record is an add-on stranger.
do
    local previousTime, previousStrangers = getGameTime, SC.PeopleStrangers
    SC.PeopleStrangers = { is = function(candidate) return candidate.id == "sc-leave-persistence" end }
    getGameTime = function() return { getWorldAgeHours = function() return 600 end } end
    local leaver = makeActor(square)
    local id = "sc-leave-persistence"
    local record = assert(SC.Registry.register(leaver, {
        id = id, recruited = false, source = "test.escort", key = "leaving-bo", personStayUntil = 610,
        personLeaving = true, identity = { forename = "Bo", surname = "Lane", gender = "male" },
    }))
    check(record.personLeaving == true and SC.Commands.restore(leaver, record),
        "an add-on's stranger told to leave registers leaving")
    local saved, saveWhy = SC.Persistence.captureRecord(record)
    check(saved and saved.personLeaving == true and saved.personStayUntil == 610 and saved.recruited == false,
        "the saved stranger is still leaving: " .. tostring(saveWhy))
    check(SC.Actor.remove(leaver), "pre-reload leaving actor cleanup verified")
    SC.Persistence.reset()
    local restored, reason = SC.Persistence.restoreAt(saved, square)
    local same = SC.Registry.byId(id)
    check(restored and same and same.actor == restored and restored ~= leaver and same.personLeaving == true
        and same.personStayUntil == 610 and same.recruited == false,
        "after loading they still leave: " .. tostring(reason))
    if restored then SC.Actor.remove(restored) end
    getGameTime, SC.PeopleStrangers = previousTime, previousStrangers
end

-- Add-on API standoffs (0.27.471): a robber saved mid-demand loads still held by
-- the standoff with the clock where it was; a row that is fighting before
-- any ending refuses the person's row. A stand-in says who is an add-on
-- stranger, as above.
do
    local previousTime, previousStrangers, previousCell = getGameTime, SC.PeopleStrangers, getCell
    local id, partner = "sc-standoff-persistence", "sc-standoff-partner"
    SC.PeopleStrangers = { is = function(candidate) return candidate.id == id or candidate.id == partner end,
        pendingDeparture = function() return nil end }
    getGameTime = function() return { getWorldAgeHours = function() return 600 end } end
    getCell = function() return { getGridSquare = function() return square end } end
    local function row(engagement)
        local bandit = { encounterSchema = 1, demandSerial = 1, engagement = engagement, threatTier = "melee" }
        if engagement == "demanding" then
            bandit.demand = { serial = 1, remainingMs = 12000, speakerKey = id, label = "two bandages",
                items = { { type = "Base.Bandage" } } }
        else
            bandit.lastContactHour = 600
        end
        return { handle = "lf-standoff:1:1", source = "test.standoff",
            members = { { key = id, role = "leader" }, { key = partner, role = "robber" } },
            bandit = bandit, anchor = { x = 10, y = 10, z = 0 }, take = { { type = "Base.Bandage", count = 2 } },
            payMs = 20000, after = "stay" }
    end
    local robber = makeActor(square)
    local record = assert(SC.Registry.register(robber, {
        id = id, recruited = false, source = "test.standoff", key = "robber-cy", personStayUntil = 610,
        identity = { forename = "Cy", surname = "Moss", gender = "male" },
    }))
    check(SC.Commands.restore(robber, record), "an add-on's stranger registers for a standoff")
    local receipt = SC.AddonStandoff.copySaved(row("demanding"), "test.standoff", id)
    check(receipt and SC.AddonStandoff.bindRestored(record, receipt) and SC.AddonStandoff.holds(record),
        "the standoff holds the robber")

    local store = SC_TEST_SET_WORLD_STORE({})
    local savePlayer = { getModData = function() return store end }
    local savedOkay, saveWhy = SC.Persistence.save(savePlayer)
    check(savedOkay, "the standoff saves: " .. tostring(saveWhy))
    local saved = store.document.companions[id]
    check(saved and saved.recruited == false and type(saved.standoff) == "table"
        and saved.standoff.handle == "lf-standoff:1:1" and saved.standoff.after == "stay"
        and saved.standoff.bandit.engagement == "demanding" and saved.standoff.bandit.demand.remainingMs == 12000
        and saved.standoff.take[1].count == 2, "the saved robber carries the standoff")

    -- The real restore: the document check, then the queued native restore.
    local function reload(document)
        if SC.Registry.byId(id) then SC.Actor.remove(SC.Registry.byId(id).actor) end
        SC.AddonStandoff.reset()
        SC.Persistence.reset()
        store.document.companions = { [id] = document }
        store.document.factionActors = {}
        local imported, why = SC.Persistence.restore(savePlayer)
        local refused = SC.Persistence.quarantineSnapshot().companions[id]
        for _ = 1, 3 do
            if SC.Registry.byId(id) or not SC.Persistence.pendingSnapshot()[id] then break end
            SC.Persistence.restorePulse()
        end
        return imported, why, SC.Registry.byId(id), refused and refused.reason
    end
    local imported, importWhy, same = reload(saved)
    check(imported and same and same.actor ~= robber, "the robber loads: " .. tostring(importWhy))
    check(same and SC.AddonStandoff.holds(same) and SC.AddonStandoff.status("test.standoff", "lf-standoff:1:1") == "pending"
        and SC.AddonStandoff.phaseOf(same.actor) == "demanding", "the standoff goes on after loading, at the demand")

    local broken = SC.StableValue.copyStrict(saved, { maxDepth = 16, maxEntries = 4096 })
    broken.standoff = row("attacking")
    local _, _, gone, goneWhy = reload(broken)
    check(gone == nil and goneWhy == "invalid standoff receipt",
        "a standoff row fighting before any ending refuses the person's row: " .. tostring(goneWhy))
    local recruited = SC.StableValue.copyStrict(saved, { maxDepth = 16, maxEntries = 4096 })
    recruited.recruited = true
    local _, _, companion, companionWhy = reload(recruited)
    check(companion == nil and companionWhy == "invalid standoff receipt",
        "a companion's row with a standoff is refused: " .. tostring(companionWhy))
    local _, _, back = reload(saved)
    check(back ~= nil and SC.AddonStandoff.holds(back), "the good row still loads")
    local function stopWhileLoading(partial)
        local P, owner, handle = SC.Persistence, "test.standoff", "lf-standoff:1:1"
        local function enqueue(actorId)
            local raw = assert(SC.StableValue.copyStrict(saved, { maxDepth = 16, maxEntries = 4096 }))
            raw.id, raw.key, raw.extra = actorId, actorId .. "-key", "keep"
            assert(P.retainForRecovery({ id = actorId, runtime = { lastStableSnapshot = raw } }))
            return raw
        end
        local original = enqueue(partner)
        if not partial then enqueue(id) end
        check(SC.AddonStandoff.status(owner, handle) == "pending"
            and SC.AddonStandoff.stop(owner, handle), "a standoff stops even with unloaded members")
        for index = 1, 32 do SC.AddonEndings.remember(owner, "lf-standoff:2:" .. index, "fled") end
        check(SC.AddonEndings.get(owner, handle) == nil and not P.pendingHold("standoff", owner, handle)
            and not SC.AddonStandoff.stop(owner, handle) and not SC.AddonStandoff.holds(back),
            "no waiting robber restarts a stopped demand after the ending is evicted")
        local ok, document = P.save(savePlayer)
        check(ok and not document.companions[id].standoff and not document.companions[partner].standoff
            and document.companions[partner].extra == "keep" and original.standoff.handle == handle,
            "every copy is released while the original receipt and unrelated raw fields are kept")
    end
    stopWhileLoading(true)
    if back then SC.Actor.remove(back.actor) end
    SC.AddonStandoff.reset()
    SC.Persistence.reset()
    SC.AddonEndings.reset()
    stopWhileLoading(false)
    SC.AddonEndings.reset()
    SC.Persistence.reset()
    -- A story moves someone who is waiting for an unloaded place.
    local function moveWhileAway()
        local P, who = SC.Persistence, "sc-story-marla"
        local raw = assert(SC.StableValue.copyStrict(saved, { maxDepth = 16, maxEntries = 4096 }))
        raw.id, raw.key, raw.extra, raw.standoff, raw.vehicle = who, "marla", "keep", nil, nil
        raw.recruited = true
        raw.order = { name = "stay", anchor = { x = 883, y = 13044, z = 3 } }
        raw.position = { x = 883.5, y = 13044.5, z = 3 }
        local mall = { x = 13893, y = 5884, z = 0 }
        local moved, why = P.movePending(who, mall)
        check(moved == false and why == "not_waiting", "someone who isn't waiting can't be moved")
        assert(P.retainForRecovery({ id = who, runtime = { lastStableSnapshot = raw } }))
        moved, why = P.movePending(who, { x = 1, y = 0 / 0, z = 0 })
        check(moved == false and why == "place_invalid", "a place that is no place")
        local requested, _, job = P.requestScheduledSave(savePlayer)
        check(requested and P.movePending(who, mall) == true and not P.isScheduledSavePending(job),
            "moving drops a save of where they were")
        local ok, document = P.save(savePlayer)
        local now = ok and document.companions[who]
        check(now and now.position.x == 13893.5 and now.position.y == 5884.5 and now.position.z == 0, "saved in the new place")
        check(now.order.anchor.x == 13893 and now.order.anchor.y == 5884 and now.order.anchor.z == 0,
            "they stay there instead of walking back")
        check(now.extra == "keep" and now.key == "marla" and now.recruited == true and raw.position.x == 883.5,
            "nothing else changes, nor the old copy")
        local other = assert(SC.StableValue.copyStrict(saved, { maxDepth = 16, maxEntries = 4096 }))
        other.id, other.key = partner, partner .. "-key"
        assert(P.retainForRecovery({ id = other.id, runtime = { lastStableSnapshot = other } }))
        check(P.movePending(other.id, mall) == false, "only a companion")
        P.reset()
    end
    moveWhileAway()
    getGameTime, SC.PeopleStrangers, getCell = previousTime, previousStrangers, previousCell
end

do
local P = SC.Persistence
local food = makeItem("Base.Rabbitmeat", { __class = "Food" })
local raw = "Rabbit Meat (Poor Cut)"
food:setName(raw)
food:setCustomName(true)
local saved = assert(P.captureDetachedItem(food))
check(saved.roots[1].customName == raw and saved.roots[1].customNameRaw == true,
    "new snapshots capture the raw name instead of the decorated food label")
local legacy = assert(P.validateDetachedItem(saved))
legacy.roots[1].customName = food:getName()
legacy.roots[1].customNameRaw = nil
check(P.verifyDetachedItem(food, legacy), "live food still matches its legacy detached receipt")
local owner = makeActor(square, makeInventory())
check(P._applyInventoryForTests(owner, legacy)
    and owner.inventory.items[1]:getDisplayName() == raw
    and owner.inventory.items[1]:getName() == food:getName()
    and owner.inventory.items[1]:getModData().customName == raw,
    "a legacy food title restores the proven original without double decoration")
local oldDetached = assert(P.restoreDetachedItem(owner, legacy))
check(oldDetached:getDisplayName() == raw and #owner.inventory.items == 2,
    "legacy detached food still reconstructs and passes exact receipt verification")
local nested = { schema = 2, complete = true, count = 2, equipment = { worn = {}, attached = {} },
    roots = {{ id = "saved-bag", type = "Base.Bag_Schoolbag", children = {legacy.roots[1]}, weaponParts = {} }} }
check(P._applyInventoryForTests(owner, nested)
    and owner.inventory.items[1]:getInventory().items[1]:getDisplayName() == raw,
    "ordinary companion restore also migrates legacy food inside a bag")
local literal = "A different (Fresh, Uncooked) title"
legacy.roots[1].customName = literal
check(P._applyInventoryForTests(owner, legacy) and owner.inventory.items[1]:getDisplayName() == literal,
    "a mismatched legacy modData value cannot overwrite an arbitrary saved title")
local decorated = food:getName()
food:setName(decorated)
local intentional = assert(P.captureDetachedItem(food))
check(intentional.roots[1].customName == decorated and P._applyInventoryForTests(owner, intentional)
    and owner.inventory.items[1]:getDisplayName() == decorated,
    "a modern literal title identical to old decoration remains unchanged")
end


local function verifyUnknownDowntimeHistory(labelKey)
    -- The saved history of a removed activity stays inert and survives the
    -- real record save, native restore adapter and next ordinary save.
    local kind = "." .. string.rep("a", 47) .. ":evening-" .. string.rep("w", 39)
    local label = not labelKey and "Evening task on the porch: 100%" or nil
    local id = labelKey and "sc-unknown-downtime-key" or "sc-unknown-downtime-history"
    local originalBridge, originalEnglish, originalLocale = SCBridge
    local language, catalogAvailable = "EN", true
    if labelKey then
        SCBridge = SCBridge or {}
        originalEnglish, originalLocale = SCBridge.addonEnglishText, SCBridge.addonLocaleText
        SCBridge.addonEnglishText = function(key)
            if catalogAvailable and key == labelKey then return "Evening task" end
        end
        SCBridge.addonLocaleText = function(key)
            if catalogAvailable and key == labelKey and language == "PTBR" then return "Tarefa da noite" end
        end
    end
    check(#kind == 96 and SC.StableValue.isAddonKind(kind)
        and not SC.StableValue.isAddonKind("ab:" .. "short")
        and not SC.StableValue.isAddonKind(string.rep("a", 49) .. ":valid")
        and not SC.StableValue.isAddonKind("good:" .. string.rep("a", 48))
        and not SC.StableValue.isAddonKind("good:-first"),
        "only a fully bounded add-on namespace may extend the saved kind")
    local history = {
        lastCompleted = { kind = kind, label = label, labelKey = labelKey, detail = "Left on the shelf", at = 4000 },
        facts = { { activity = kind, completedAt = 4000, weather = "rain" } },
    }
    local function validHistory(saved)
        local last, facts = saved.lastCompleted, saved.facts
        local fact = facts and facts[1]
        return last and last.kind == kind and last.label == label and last.labelKey == labelKey
            and last.detail == "Left on the shelf" and last.at == 4000
            and #facts == 1 and fact.activity == kind and fact.completedAt == 4000
            and fact.weather == "rain" and fact.definition == nil
    end

    local actor = makeActor(square)
    local record = assert(SC.Registry.register(actor, {
        id = id, recruited = true,
        identity = { forename = "Nia", surname = "Cole", gender = "female" },
        state = { downtime = history },
    }))
    check(validHistory(record.state.downtime), "registry normalization preserves the full removed kind and title")
    check(SC.Commands.restore(actor, record), "history fixture starts an ordinary recruited companion")
    local store = SC_TEST_SET_WORLD_STORE({})
    local player = { getModData = function() return store end }
    local saved, first = SC.Persistence.save(player)
    check(saved and validHistory(first.companions[id].downtime),
        "the first save keeps unknown downtime history as plain data")
    if labelKey then
        check(SC.AddonText.resolve({ translate = first.companions[id].downtime.lastCompleted.labelKey }, 48)
            == "Evening task", "completed downtime saved in English still resolves its source key")
        language = "PTBR"
    end
    check(SC.Actor.remove(actor), "orphan history fixture removes its pre-reload actor")
    store.document.companions, store.document.factionActors = { [id] = first.companions[id] }, {}
    local imported = SC.Persistence.restore(player)
    local after = SC.Registry.byId(id)
    check(imported and (after or SC.Persistence.isPending(id)), "ordinary import accepts a missing activity kind")
    if not after then
        check(SC.Persistence.reset(), "pending import can be handed to the stock activation adapter")
        local activated, reason = SC.Persistence.restoreAt(first.companions[id], square)
        check(activated, "stock activation restores the history without its owner: " .. tostring(reason))
        after = assert(SC.Registry.byId(id))
    end
    check(after.actor ~= actor and validHistory(after.state.downtime), "restored history never binds an activity")
    local restored = SC.Commands.peek(after.actor).lastDowntime
    check(restored.kind == kind and restored.label == label and restored.labelKey == labelKey and restored.at == 4000,
        "the revived companion retains plain history while the add-on is absent")
    if labelKey then
        check(SC.AddonText.resolve({ translate = restored.labelKey }, 48) == "Tarefa da noite",
            "restored downtime reflects the locale selected after saving")
        catalogAvailable = false
    end
    check(SC.Personality.adjustDowntime(after.personalityProfile, { kind = kind }) == 0,
        "the personality reader has no adjustment for a missing activity kind")
    local savedAgain, second = SC.Persistence.save(player)
    check(savedAgain and validHistory(second.companions[id].downtime),
        "a second save preserves the same unknown kind and every stored history field")
    check(SC.Actor.remove(after.actor), "orphan history fixture cleans up its restored actor")
    if labelKey then
        SCBridge.addonEnglishText, SCBridge.addonLocaleText = originalEnglish, originalLocale
        SCBridge = originalBridge
    end
end
verifyUnknownDowntimeHistory()
verifyUnknownDowntimeHistory("UI_Test_RemovedDowntimeLabel")

do
    local id, key = "sc-folk-name-translation", "UI_Test_SavedFolkName"
    local originalBridge = SCBridge
    local locale, available = "EN", true
    SCBridge = {
        addonEnglishText = function(request) if available and request == key then return "Ella" end end,
        addonLocaleText = function(request)
            if available and request == key and locale == "PTBR" then return "Elaine" end
        end,
    }
    local actor = makeActor(square)
    function actor:getDescriptor()
        return {
            getForename = function() return "Ella" end,
            getSurname = function() return "Cade" end,
            isFemale = function() return true end,
        }
    end
    local record = assert(SC.Registry.register(actor, {
        id = id, recruited = true, identity = {
            forename = "Fellow", surname = "Cade", gender = "female",
            nameText = { forename = { translate = key } },
        },
    }))
    check(SC.Commands.restore(actor, record), "translated identity fixture joins as an ordinary companion")
    check(SC.Names.displayName(record, false) == "Ella Cade", "old locale projects the saved Folk identity")
    local store = SC_TEST_SET_WORLD_STORE({})
    local player = { getModData = function() return store end }
    local saved, first = SC.Persistence.save(player)
    local snapshot = saved and first.companions[id]
    check(snapshot and snapshot.identity.forename == "Fellow"
        and snapshot.identity.nameText.forename.translate == key,
        "world save keeps only the stable authored key and canonical native name")
    check(SC.Actor.remove(actor), "remove the pre-reload Folk companion")
    store.document.companions, store.document.factionActors = { [id] = snapshot }, {}
    locale = "PTBR"
    local imported, importReason = SC.Persistence.restore(player)
    local after = SC.Registry.byId(id)
    check(imported and (after or SC.Persistence.isPending(id)),
        "world import accepts a translated Folk identity: " .. tostring(importReason))
    if not after then
        check(SC.Persistence.reset(), "handoff pending load to the stock restore adapter")
        local activated, activationReason = SC.Persistence.restoreAt(snapshot, square)
        check(activated, "activate saved translated companion: " .. tostring(activationReason))
        after = assert(SC.Registry.byId(id))
    end
    check(after.actor ~= actor and after.identity.nameText.forename.translate == key
        and SC.Names.displayName(after, false) == "Elaine Cade",
        "restored companion projects the new locale without changing the key")
    available = false
    check(SC.Names.displayName(after, false) == "Fellow Cade",
        "a removed Folk add-on falls back to the stable native name")
    local savedAgain, second = SC.Persistence.save(player)
    check(savedAgain and second.companions[id].identity.forename == "Fellow"
        and second.companions[id].identity.nameText.forename.translate == key,
        "a later ordinary save retains keys from removed Folk add-ons")
    check(SC.Actor.remove(after.actor), "remove the restored Folk actor")
    SCBridge = originalBridge
end

do
    local id = "sc-removed-order"
    local kind = "test.orphan:" .. string.rep("long_order_", 4) .. "end"
    local workTarget = { x = 50, y = 60, z = 0, objectIndex = 2, kind = "barricade" }
    local order = {
        current = kind, anchor = { x = 51, y = 61, z = 0 }, workMode = "build",
        workTarget = workTarget, returnOrder = kind, returnWorkMode = "craft",
        commandSerial = 13, followDistance = 5, allowOverload = true,
    }
    local previousRegistry = SC.OrderRegistry
    SC.OrderRegistry = SC.OrderRegistry or {}
    local previousLookup = SC.OrderRegistry.isAddonOrderRegistered
    SC.OrderRegistry.isAddonOrderRegistered = function(requested) return requested == kind end
    local previousDefault = SC.Config._setForTests("defaultOrder", "stay")

    local actor = makeActor(square, makeInventory({ makeItem("Base.Bandage") }))
    local record = assert(SC.Registry.register(actor, {
        id = id, recruited = true, identity = { forename = "Ada", surname = "Reed", gender = "female" },
        state = { order = order, group = "Alpha" },
    }))
    check(SC.Commands.restore(actor, record), "a registered extension order restores into live command state")
    check(SC.Commands.peek(actor).order == kind, "registered extension retains its precise ID")
    local snapshot = assert(SC.Persistence.captureRecord(record))
    check(snapshot.order.current == kind and snapshot.order.returnOrder == kind and #kind > 32,
        "capture preserves the complete registered order IDs")
    check(SC.Actor.remove(actor), "remove the registered-order control before recovery")

    local notices, events = {}, 0
    local previousPrint = print
    print = function(message)
        if string.find(message, "[order-orphan:", 1, true) then
            notices[#notices + 1] = message
        else
            previousPrint(message)
        end
    end
    SC.Lifecycle.on("order.changed", "order-restore-test", function() events = events + 1 end)
    local stillRegistered = assert(SC.Persistence.restoreAt(snapshot, square))
    check(SC.Commands.peek(stillRegistered).order == kind and #notices == 0,
        "a cold restore with the definition present retains the order without a notice")
    check(SC.Actor.remove(stillRegistered), "remove the cold registered control")
    SC.OrderRegistry.isAddonOrderRegistered = nil

    local restored = assert(SC.Persistence.restoreAt(snapshot, square))
    local state = SC.Commands.peek(restored)
    check(state.order == "stay" and state.commandSerial == 13 and state.followDistance == 5
            and state.allowOverload and state.group == "Alpha",
        "missing order chooses the recruited default and retains preferences and command serial")
    check(state.anchor == nil and state.workMode == "auto" and state.workTarget == nil
            and state.returnOrder == nil and state.returnWorkMode == nil,
        "the removed order leaves no native target or return-state lease")
    check(#notices == 1 and string.find(notices[1], id, 1, true)
            and string.find(notices[1], kind, 1, true)
            and string.find(notices[1], "reverted to stay", 1, true),
        "one committed recovery logs the companion, exact removed kind and replacement")
    SC.Persistence.finishRestoredActor(restored, snapshot)
    local savedAgain = assert(SC.Persistence.captureRecord(assert(SC.Registry.byId(id))))
    check(savedAgain.order.current == "stay" and savedAgain.inventory.count >= 1
            and snapshot.order.current == kind and snapshot.order.workTarget.x == workTarget.x
            and #notices == 1 and events == 0,
        "normal capture saves the default and owned items without modifying the original or emitting an order event")
    check(SC.Actor.remove(restored), "remove the restored order fixture")

    local priorCell = getCell
    getCell = function()
        return { getGridSquare = function(_, x, y, z)
            if x == snapshot.position.x and y == snapshot.position.y and z == snapshot.position.z then return square end
        end }
    end
    local delayedId = "sc-removed-order-delayed"
    local delayed = assert(SC.StableValue.copyStrict(snapshot))
    delayed.id = delayedId
    check(SC.Actor._setProviderForTests(deferredProvider), "use the real pending restore adapter")
    deferredProvider.polls = 0
    check(SC.Persistence.retainForRecovery({
        id = delayedId, recruited = true, runtime = { lastStableSnapshot = delayed },
    }), "queue the unmodified missing-order snapshot for delayed recovery")
    SC.Persistence.restorePulse()
    check(SC.Registry.byId(delayedId) == nil and #notices == 1
            and SC.Persistence.pendingSnapshot()[delayedId].hasSpawnTicket,
        "an uncommitted native ticket produces no missing order notice")
    SC.Persistence.restorePulse()
    local delayedRecord = assert(SC.Registry.byId(delayedId))
    check(delayedRecord.order == "stay" and #notices == 2 and
            string.find(notices[2], delayedId, 1, true) and events == 0,
        "the delayed commit logs its own companion once")
    check(SC.Actor.remove(delayedRecord.actor), "remove the delayed order fixture")
    check(SC.Actor._setProviderForTests(provider), "restore the immediate provider")
    getCell = priorCell

    local stranger = assert(SC.StableValue.copyStrict(snapshot))
    stranger.id, stranger.recruited, stranger.factionId = "sc-removed-order-stranger", false, "household-order-test"
    local strangerActor = assert(SC.Persistence.restoreAt(stranger, square))
    check(SC.Commands.peek(strangerActor).order == "wander" and #notices == 3,
        "the unrecruited default is Wander")
    check(SC.Actor.remove(strangerActor), "remove the stranger fixture")

    local legacy = assert(SC.StableValue.copyStrict(snapshot))
    legacy.id, legacy.order.current = "sc-legacy-missing-order", "unknown_legacy_order"
    local legacyActor = assert(SC.Persistence.restoreAt(legacy, square))
    check(SC.Commands.peek(legacyActor).order == "stay" and #notices == 3 and events == 0,
        "legacy unqualified values retain their existing silent normalization")
    check(SC.Actor.remove(legacyActor), "remove the legacy fixture")

    SC.Lifecycle.off("order.changed", "order-restore-test")
    SC.Config._setForTests("defaultOrder", previousDefault)
    SC.OrderRegistry.isAddonOrderRegistered = previousLookup
    SC.OrderRegistry = previousRegistry
    print = previousPrint
    SC_TEST_REPORT = "ORDER_ORPHAN_PASS committed_notices=3 pending_notices=0 restored_event_count=0"
end

do
    local id, source = "sc-story-save", "test.absent-story"
    local line = "You came back for me at the bridge."
    local actor = makeActor(square, makeInventory({ makeItem("Base.Bandage") }))
    local memories = {}
    local maximum = SC.Config.get("maxMemories")
    for index = 1, maximum do memories[index] = { kind = "old", at = index, impact = 1 } end
    local companion = assert(SC.Registry.register(actor, {
        id = id, recruited = true, identity = { forename = "Robin", surname = "Shaw", gender = "female" },
        state = { personality = { memories = memories } },
    }))
    assert(SC.Commands.restore(actor, companion))
    assert(SC.Commands.rememberStory(actor, companion, source, line))
    local row = SC.Commands.peek(actor).memories[maximum + 1]
    row.told = true

    local store = SC_TEST_SET_WORLD_STORE({})
    local player = { getModData = function() return store end }
    check(SC.Commands.issue(id, "stay", nil, player), "story memory survives the normal order handoff")
    local saved, world = SC.Persistence.save(player)
    local snapshot = saved and world.companions[id]
    check(snapshot and #snapshot.personality.memories == maximum + 1
        and snapshot.personality.memories[maximum + 1].told == true,
        "story row and told flag save alongside all 64 ordinary memories")
    assert(SC.Actor.remove(actor))
    store.document.companions, store.document.factionActors = { [id] = snapshot }, {}
    local imported, importReason = SC.Persistence.restore(player)
    check(imported and (SC.Registry.byId(id) or SC.Persistence.isPending(id)),
        "world import accepts a story memory from an absent add-on: " .. tostring(importReason))
    local after = SC.Registry.byId(id)
    if not after then
        assert(SC.Persistence.reset())
        assert(SC.Persistence.restoreAt(snapshot, square))
        after = assert(SC.Registry.byId(id))
    end
    local function keepsStory()
        for _, memory in ipairs(SC.Commands.peek(after.actor).memories) do
            if memory.kind == "addon_story" and memory.source == source and memory.told == true
                and SC.Relationship.memoryText(memory) == line then return true end
        end
    end
    check(keepsStory(), "cold restore keeps the told flag and saved text without the author")
    local move = SC.GameplayUtil.move
    SC.GameplayUtil.move = function(candidate, movement, options)
        if candidate == after.actor and movement == "walk" and options.action == "leave_group" then return true end
        return move(candidate, movement, options)
    end
    local dismissed, dismissalReason = SC.Commands.issue(id, "dismiss", nil, player)
    check(dismissed and not after.recruited and keepsStory(),
        "ordinary dismissal preserves the memory: " .. tostring(dismissalReason))
    local recruited, recruitReason = SC.Commands.issue(id, "recruit", nil, player)
    check(recruited and after.recruited and keepsStory(),
        "ordinary recruitment preserves the memory: " .. tostring(recruitReason))
    SC.GameplayUtil.move = move
    local savedAgain, nextWorld = SC.Persistence.save(player)
    check(savedAgain and #nextWorld.companions[id].personality.memories == maximum + 1,
        "the same world can save the retained story after the companion returns")
    assert(SC.Actor.remove(after.actor))
end

print("CHARACTER_DEPTH_PERSISTENCE_PASS checks=" .. tostring(checks))
