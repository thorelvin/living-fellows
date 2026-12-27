-- SPDX-License-Identifier: MIT
-- One meal per persisted base job. Native recipe actions own the actual food
-- conversion; exact-item transfers and the job receipt own the surrounding work.
if type(require) == "function" then require "SCLifecycle" end
if type(require) == "function" then
    require "SCCustody"
    require "SCCustodyWorkChecks"
    pcall(require, "SCBaseLife")
    pcall(require, "SCChefHeat")
    pcall(require, "TimedActions/ISTimedActionQueue")
    pcall(require, "TimedActions/ISAddItemInRecipe")
    pcall(require, "TimedActions/ISTakeWaterAction")
    pcall(require, "TimedActions/ISToggleStoveAction")
    pcall(require, "Entity/TimedActions/ISHandcraftAction")
end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.ChefWork = SC.ChefWork or {}
local Chef = SC.ChefWork
local Custody = SC.Custody
local Checks = SC.CustodyWorkChecks
local Heat = SC.ChefHeat
local states = setmetatable({}, { __mode = "k" })
local scans = setmetatable({}, { __mode = "k" })
local autoChecks = setmetatable({}, { __mode = "k" })
local recipes = {
    { name = "Salad", base = "Base.Bowl", hot = false },
    { name = "Sandwich", base = "Base.BreadSlices", hot = false },
    { name = "Soup", base = "Base.Pot", hot = true, portioned = true },
    { id = "fish_soup", name = "Soup", base = "Base.Pot", hot = true,
        portioned = true, ingredient = "Base.FishFillet" },
    { id = "fish_stew", name = "Stew", base = "Base.Pot", hot = true,
        portioned = true, ingredient = "Base.FishFillet" },
    { id = "venison_stew", name = "Stew", base = "Base.Pot", hot = true,
        portioned = true, ingredient = "Base.Venison" },
    { id = "venison_sandwich", name = "Sandwich", base = "Base.BreadSlices",
        hot = false, ingredient = "Base.Venison" },
    { id = "stir_fry", name = "Stir fry", base = "Base.Pan", hot = true },
    { id = "pasta", name = "PastaPot", base = "Base.Pot", hot = true,
        portioned = true, water = 1.5, dry = "Base.Pasta",
        preparedBase = "Base.WaterPotPasta" },
}
local preparedTypes = {
    ["Base.Salad"] = true, ["Base.Sandwich"] = true,
    ["Base.PotOfSoupRecipe"] = true, ["Base.SoupBowl"] = true,
    ["Base.SoupBowlClay"] = true, ["Base.PotOfStew"] = true,
    ["Base.StewBowl"] = true, ["Base.StewBowlClay"] = true,
    ["Base.PanFriedVegetables"] = true, ["Base.PastaPot"] = true,
    ["Base.PastaBowl"] = true, ["Base.PastaBowlClay"] = true,
}

local function U() return SC.GameplayUtil end
local function call(object, method, ...) return U().call(object, method, ...) end
local function now() return U().nowMs() end
local function numeric(value)
    if type(value) == "number" then return value end
    return value ~= nil and tonumber(tostring(value)) or nil
end
local function waterRequired(spec)
    return spec.base == "Base.Pot" and (spec.water or 0.9) or 0
end
local function usablePotFluid(item, required)
    if SC.CleaningSupplies and SC.CleaningSupplies.containsCleaner(item) then return false end
    local fluid = select(1, call(item, "getFluidContainer"))
    if not fluid or select(1, call(fluid, "isTainted")) == true
        or select(1, call(item, "isTaintedWater")) == true then
        return false, fluid
    end
    if (numeric(select(1, call(fluid, "getCapacity"))) or 0) < required then
        return false, fluid
    end
    local amount = numeric(select(1, call(fluid, "getAmount"))) or 0
    if amount > 0 then
        local primary = select(1, call(fluid, "getPrimaryFluid"))
        if select(1, call(primary, "getFluidTypeString")) ~= "Water" then
            return false, fluid
        end
        local primaryAmount = numeric(select(1, call(fluid,
            "getPrimaryFluidAmount")))
        -- A water-dominant mixture is not the same as the clean water the
        -- handcraft recipe consumes. Keep a partly filled pot water-only.
        if not primaryAmount or primaryAmount + 0.001 < amount then
            return false, fluid
        end
        if Fluid and Fluid.Water
            and select(1, call(fluid, "contains", Fluid.Water)) ~= true then
            return false, fluid
        end
    end
    return true, fluid, amount
end
local function contains(container, item)
    return container and item and U().inventoryContains(container, item) == true
end
local function safeFood(item, willCook, allowFrozen)
    if item == nil then return false end
    for _, method in ipairs({ "isRotten", "isBurnt", "isPoisonous" }) do
        if select(1, call(item, method)) == true then return false end
    end
    if not allowFrozen and select(1, call(item, "isFrozen")) == true then
        return false
    end
    if (numeric(select(1, call(item, "getPoisonPower"))) or 0) > 0 then return false end
    if not willCook and select(1, call(item, "isbDangerousUncooked")) == true
        and select(1, call(item, "isCooked")) ~= true then return false end
    return true
end

local function heatFinished(state)
    if state.heatPurpose == "ingredient" then
        return select(1, call(state.resultItem, "isCooked")) == true
            and safeFood(state.resultItem)
    end
    return Chef.isPrepared(state.resultItem)
end

local function finishHeat(state, job)
    if state.heatPurpose == "ingredient" then
        if not heatFinished(state) then return false, "chef_venison_not_safe", true end
        state.heatPurpose = nil
        job.target.heatPurpose = nil
        job.target.ownOven = nil
        job.target.prepVenison = false
        job.target.cookPhase = "prep_venison_cooked"
        state.phase = "select_ingredient"
        state.nativeCommitted = true
    else
        state.phase = state.spec.portioned and "portion" or "deposit"
    end
    return true
end

function Chef.isPrepared(item)
    local itemType = U().itemType(item)
    if not preparedTypes[itemType] or not safeFood(item) then return false end
    if (itemType == "Base.PotOfSoupRecipe" or itemType == "Base.PotOfStew"
        or itemType == "Base.PanFriedVegetables" or itemType == "Base.PastaPot"
        or itemType == "Base.SoupBowl" or itemType == "Base.SoupBowlClay"
        or itemType == "Base.StewBowl" or itemType == "Base.StewBowlClay"
        or itemType == "Base.PastaBowl" or itemType == "Base.PastaBowlClay")
        and select(1, call(item, "isCooked")) ~= true then
        return false
    end
    return true
end

local function containerFor(object)
    local container = select(1, call(object, "getContainer"))
    return container, container and tostring(select(1, call(container, "getType")) or "") or ""
end

local function poweredFridge(container, kind)
    return kind == "fridge" and select(1, call(container, "isPowered")) == true
end

-- Walk every camp area, including linked floors, in bounded slices. Building
-- a fixed 1600-square list skipped later floors in larger camps.
local function nextCampScanPoint(scan)
    local zones = scan.zones
    if #zones == 0 then return nil, true end
    for _ = 1, 128 do
        local unfinished = false
        for _, zone in ipairs(zones) do
            if not zone.done then unfinished = true break end
        end
        if not unfinished then return nil, true end
        local zone = zones[scan.zoneIndex]
        scan.zoneIndex = scan.zoneIndex % #zones + 1
        if zone and not zone.done then
            local x, y = zone.x, zone.y
            zone.x = zone.x + 1
            if zone.x > zone.x2 then zone.x, zone.y = zone.x1, zone.y + 1 end
            if zone.y > zone.y2 then zone.done = true end
            local key = x .. ":" .. y .. ":" .. zone.z
            if not scan.seen[key] then
                scan.seen[key] = true
                return { x = x, y = y, z = zone.z }, false
            end
        end
    end
    return nil, false
end

local function campScan(base, retainCompleted)
    local scan = scans[base]
    if scan and scan.done
        and (retainCompleted == true or now() - scan.finishedAt < 12000) then
        return scan
    end
    if not scan or (scan.done and now() - scan.finishedAt >= 12000) then
        scan = { zones = {}, zoneIndex = 1, seen = {}, containers = {},
            fridges = {}, ovens = {}, fires = {}, fireGround = {}, water = {},
            craftSurfaces = {}, done = false }
        for _, zone in ipairs(base.zones or {}) do
            if zone.kind == "area" then
                scan.zones[#scan.zones + 1] = {
                    x1 = zone.x1, x2 = zone.x2, y2 = zone.y2,
                    x = zone.x1, y = zone.y1, z = zone.z,
                }
            end
        end
        scans[base] = scan
    end
    for _ = 1, 24 do
        local point, exhausted = nextCampScanPoint(scan)
        if not point then
            if exhausted then scan.done, scan.finishedAt = true, now() end
            break
        end
        local square = U().gridSquare(point.x, point.y, point.z)
        if square and SC.BaseLife.isInside(point) then
            U().squareObjects(square, function(object)
                local stockSurface, checked = call(object, "isGenericCraftingSurface")
                if stockSurface == true or not checked and (function()
                    local sprite = select(1, call(object, "getSprite"))
                    local props = sprite and select(1, call(sprite, "getProperties"))
                    return props and select(1, call(props, "has", "IsTable")) == true
                        and select(1, call(props, "has", "Surface")) == true
                end)() then
                    scan.craftSurfaces[#scan.craftSurfaces + 1] = object
                end
                local container, kind = containerFor(object)
                if container then
                    local row = { object = object, container = container, kind = kind }
                    scan.containers[#scan.containers + 1] = row
                    if kind == "fridge" then
                        scan.fridges[#scan.fridges + 1] = row
                    end
                end
                if type(instanceof) == "function" and instanceof(object, "IsoStove") then
                    scan.ovens[#scan.ovens + 1] = object
                end
                if select(1, call(object, "isWaterSource")) == true
                    and select(1, call(object, "getFluidAmount")) then
                    scan.water[#scan.water + 1] = object
                end
            end, 48)
            if Heat and select(1, call(square, "isOutside")) == true then
                local existing = Heat.onSquare(square)
                if existing then
                    scan.fires[#scan.fires + 1] = existing
                elseif point.z == 0 and Heat.bareGround(square) then
                    scan.fireGround[#scan.fireGround + 1] = square
                end
            end
        end
    end
    return scan
end

function Chef.craftSurfaces(base)
    local scan = campScan(base)
    return scan.craftSurfaces, scan.done
end

function Chef.preservationOvens(base)
    if not base then return nil end
    local scan = campScan(base)
    return scan.done and scan.ovens or nil
end

local function markedContainerMap()
    local marked = {}
    for _, storage in ipairs(SC.BaseLife.storageRows(nil, false)) do
        local container = SC.BaseLife.resolveContainer(storage)
        if container then marked[container] = storage end
    end
    return marked
end

local function sources(scan, marked, wanted, actor, job)
    local result, seen = {job = job}, {}
    local storages = {}
    if wanted then
        for _, category in ipairs(wanted) do
            for _, storage in ipairs(SC.BaseLife.storageRows(category, true)) do
                storages[#storages + 1] = storage
            end
        end
    else
        storages = SC.BaseLife.storageRows(nil, true)
    end
    for _, storage in ipairs(storages) do
        local container, object = SC.BaseLife.resolveContainer(storage),
            SC.BaseLife.resolveObject(storage)
        if container and object and not seen[container] then
            seen[container] = true
            result[#result + 1] = { container = container, object = object,
                storage = storage }
        end
    end
    for _, row in ipairs(scan.containers) do
        if not seen[row.container] and marked[row.container] == nil then
            seen[row.container] = true
            result[#result + 1] = row
        end
    end
    local inventory = actor and U().inventory(actor)
    if inventory and not seen[inventory] then
        result[#result + 1] = { container = inventory, object = actor,
            carried = true }
    end
    return result
end

local function foreignSupply(job, item)
    local data = select(1, call(item, "getModData"))
    local token = type(data) == "table" and data.SC_ChefSupplyReceipt
    if not token then return false end
    local supplies = job and job.target and job.target.chefSupplies
    for _, receipt in ipairs(type(supplies) == "table" and supplies or {}) do
        if type(receipt) == "table" and receipt.token == token then return false end
    end
    return SC.BaseLife.chefSupplyReserved(data)
end

local function withdrawalAllowed(row, item, job)
    if not contains(row.container, item) or foreignSupply(job, item) then return false end
    if row.storage then
        if not SC.BaseLife.withdrawable(row.storage)
            or SC.BaseLife.storage(row.storage.id) ~= row.storage
            or SC.BaseLife.resolveContainer(row.storage) ~= row.container then return false end
        return SC.BaseLife.availableCountExact(row.storage, U().itemType(item)) > 0
    end
    return true
end

local function bestItem(rows, predicate)
    local best, bestRow, age = nil, nil, -math.huge
    for _, row in ipairs(rows) do
        for _, item in ipairs(U().inventoryItems(row.container, 500)) do
            if predicate(item) and withdrawalAllowed(row, item, rows.job) then
                local itemAge = numeric(select(1, call(item, "getAge"))) or 0
                if not best or itemAge > age then
                    best, bestRow, age = item, row, itemAge
                end
            end
        end
    end
    return bestRow, best
end

local function recipeByName(name)
    if type(getEvolvedRecipes) ~= "function" then return nil end
    local list = getEvolvedRecipes()
    for index = 0, U().listSize(list) - 1 do
        local recipe = U().listGet(list, index)
        if select(1, call(recipe, "getUntranslatedName")) == name then return recipe end
    end
    return nil
end

local Tin = {}

function Tin.unprotected(actor, item, job)
    return not (SC.PersonalItems and SC.PersonalItems.isProtected(item, actor,
        "chef_supply", nil, job and job.id))
end

local function eligibleIngredient(recipe, actor, baseItem, rows, spec)
    if not ArrayList or type(ArrayList.new) ~= "function" then
        return nil, nil, "recipe_container_list_missing"
    end
    local containers = ArrayList.new()
    for _, row in ipairs(rows) do containers:add(row.container) end
    local eligible = select(1, call(recipe, "getItemsCanBeUse", actor, baseItem, containers))
    if not eligible then return nil, nil, "recipe_ingredients_unavailable" end
    local allowed = {}
    for index = 0, U().listSize(eligible) - 1 do
        allowed[U().listGet(eligible, index)] = true
    end
    local row, item = bestItem(rows, function(candidate)
        if allowed[candidate] ~= true or not safeFood(candidate, spec.hot) then return false end
        local opening = select(1, call(candidate, "getOpeningRecipe"))
        local kind = U().itemType(candidate)
        return (not opening or opening == "") and kind ~= "Base.MysteryCan" and kind ~= "Base.DentedCan"
            and (not spec.ingredient or kind == spec.ingredient)
    end)
    return row, item, item and nil or "chef_ingredient_missing"
end

function Tin.opener(actor, rows)
    local function usable(item)
        return SC.Needs.mealCanOpener(actor, item) and Tin.unprotected(actor, item, rows.job)
    end
    local marked = { job = rows.job }
    for _, row in ipairs(rows) do
        if row.carried then
            for _, item in ipairs(U().inventoryItemsDeep(row.container, 240, 12)) do
                if usable(item) and not foreignSupply(rows.job, item) then return row, item end
            end
        elseif row.storage and SC.BaseLife.storageAcceptsDeposit(row.storage, row.container) then
            marked[#marked + 1] = row
        end
    end
    return bestItem(marked, usable)
end

function Tin.ingredient(actor, rows, recipe, spec)
    if spec.ingredient or not SC.Needs or not SC.Needs.labelledTinRecipe
        or not SC.NativeHabitActions or not instanceItem then return nil end
    local marked = { job = rows.job }
    for _, row in ipairs(rows) do
        if row.storage or row.carried then marked[#marked + 1] = row end
    end
    local checked, opener
    local compatible = {}
    return bestItem(marked, function(item)
        local opening, needsOpener = SC.Needs.labelledTinRecipe(actor, item)
        if not opening or not Tin.unprotected(actor, item, rows.job) then return false end
        local fullType = U().itemType(item)
        if compatible[fullType] == nil then
            local output = SC.NativeHabitActions.tinOutputType(opening, item)
            local ok, preview = false, nil
            if output then ok, preview = pcall(instanceItem, output) end
            compatible[fullType] = ok and safeFood(preview, spec.hot)
                and select(1, call(recipe, "getItemRecipe", preview)) ~= nil
        end
        if not compatible[fullType] then return false end
        if needsOpener and not checked then
            local _, available = Tin.opener(actor, rows)
            opener, checked = available, true
        end
        return not needsOpener or opener ~= nil
    end)
end

local function previewBase(spec, baseItem, bread)
    if not spec.preparedBase and baseItem then return baseItem end
    if not spec.preparedBase and not bread then return nil end
    if not instanceItem then return nil end
    local kind = spec.preparedBase or spec.base
    local ok, item = pcall(instanceItem, kind)
    return ok and item or nil
end

local function storageDestinations(scan, item)
    local preferred, fallback, unmarkedCold, unmarkedOther, seen = {}, {}, {}, {}, {}
    local marked = markedContainerMap()
    local categories = item and { SC.BaseLife.foodDepositCategory(item) }
        or { "fresh_food", "food" }
    for _, category in ipairs(categories) do
        for _, storage in ipairs(SC.BaseLife.depositStorageRows(category)) do
            local container, object = SC.BaseLife.resolveContainer(storage),
                SC.BaseLife.resolveObject(storage)
            if container and object and not seen[container] then
                seen[container] = true
                local row = { container = container, object = object, storage = storage }
                local kind = tostring(select(1, call(container, "getType")) or "")
                local rows = poweredFridge(container, kind) and preferred or fallback
                rows[#rows + 1] = row
            end
        end
    end
    for _, row in ipairs(scan.fridges) do
        if not seen[row.container] and marked[row.container] == nil then
            seen[row.container] = true
            local kind = tostring(select(1, call(row.container, "getType")) or "")
            local rows = poweredFridge(row.container, kind) and unmarkedCold or unmarkedOther
            rows[#rows + 1] = row
        end
    end
    local result = preferred
    for _, row in ipairs(fallback) do result[#result + 1] = row end
    for _, row in ipairs(unmarkedCold) do result[#result + 1] = row end
    for _, row in ipairs(unmarkedOther) do result[#result + 1] = row end
    return result
end

local function approach(actor, object, action)
    local at, targets, reason = U().directInteractionAccess(actor, object)
    if at == true then return true, "at_" .. action end
    if reason == "no_interaction_targets" then return false, reason, true end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable", true
    end
    local handled, pathReason = SC.Navigation.requestAny(actor, targets, "walk", {
        action = action, targetSquare = U().squareOf(object), object = object,
        arrivalDistance = 0.35, requireSameSquare = true,
        continuousApproach = true, workCampOnly = true, workReach = true,
    })
    return false, handled and pathReason or pathReason or "chef_approach_failed",
        handled ~= true
end

local function approachOutdoor(actor, cooker, action)
    local at, targets = Heat.access(cooker, actor)
    if at then return true end
    if #targets == 0 then return false, "chef_fire_stand_unavailable", true end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable", true
    end
    local handled, why = SC.Navigation.requestAny(actor, targets, "walk", {
        action = action, targetSquare = cooker.square, object = cooker.object,
        arrivalDistance = 0.35, requireSameSquare = true,
        continuousApproach = true, workCampOnly = true, workReach = true,
    })
    return false, why or "chef_fire_approach_failed", handled ~= true
end

local function approachCraftSurface(actor, scan)
    if not HandcraftLogic then return false, "chef_craft_logic_missing", true end
    local logic = HandcraftLogic.new(actor, nil, nil)
    if type(logic.findCraftSurface) ~= "function" then
        return true -- lightweight controller harness has no native surface API
    end
    local nearby = logic:findCraftSurface(actor, 2)
    if nearby then return true, nearby end
    for _, object in ipairs(scan.craftSurfaces or {}) do
        if select(1, U().directInteractionAccess(actor, object)) == true then
            return true, object
        end
    end
    for _, object in ipairs(scan.craftSurfaces or {}) do
        local at, reason, terminal = approach(actor, object,
            "chef_craft_surface")
        if not at then return false, reason, terminal end
        return true, object
    end
    return false, "chef_craft_surface_missing", true
end

local function craftCapacity(actor, reserve)
    local inventory = U().inventory(actor)
    local weight = numeric(select(1, call(inventory, "getCapacityWeight")))
    -- Cooking is a short carry inside camp: the ingredients and pot must fit
    -- the physical inventory. The Strength limit would refuse an ordinarily
    -- equipped chef long before vanilla's own crafting does.
    local capacity = numeric(select(1, call(inventory, "getEffectiveCapacity", actor)))
    if weight and capacity and weight + reserve > capacity then
        return false, "chef_carry_capacity_low", true
    end
    return true
end
local function supplySource(row)
    if row.carried then return { carried = true } end
    if row.storage then return { storageId = row.storage.id } end
    local x, y, z = U().position(row.object)
    local index = select(1, call(row.object, "getObjectIndex"))
    return { x = x, y = y, z = z, index = index }
end

local function recordSupply(state, row, item, tinSupply)
    local job = state.job
    if not job or not job.target or foreignSupply(job, item) then return false end
    local data = select(1, call(item, "getModData"))
    local id = select(1, call(item, "getID"))
    if type(data) ~= "table" or id == nil then return false end
    job.target.chefSupplies = job.target.chefSupplies or {}
    for _, receipt in ipairs(job.target.chefSupplies) do
        if receipt.token == data.SC_ChefSupplyReceipt then return true end
    end
    local serial = math.max(tonumber(job.target.chefSupplySerial) or 0, #job.target.chefSupplies) + 1
    job.target.chefSupplySerial = serial
    local token = tostring(job.id) .. ":" .. tostring(serial)
    local source = supplySource(row)
    if not source.carried and source.storageId == nil
        and (source.x == nil or source.index == nil) then return false end
    data.SC_ChefSupplyReceipt = token
    job.target.chefSupplies[#job.target.chefSupplies + 1] = {
        token = token, oldId = id, source = source, tinSupply = tinSupply,
    }
    return true
end

local function take(actor, state, row, item, tinSupply)
    if tinSupply and not Tin.unprotected(actor, item, state.job) then
        return false, "chef_supply_changed", true
    end
    if row.carried then
        if not contains(U().inventory(actor), item) then
            return false, "chef_supply_missing", true end
        if not recordSupply(state, row, item, tinSupply) then
            return false, "chef_supply_receipt_unavailable", true end
        return true, "chef_supply_carried", false
    end
    local at, reason, terminal = approach(actor, row.object, "chef_take_supply")
    -- A walk in progress is handled work; an unreachable target is not. The
    -- earlier `terminal and false or true` always produced true (its middle
    -- operand is false), the pitfall SCNavigation documents at its passage
    -- check, so every failed approach also reported progress.
    if not at then return not terminal, reason, terminal end
    if not withdrawalAllowed(row, item, state.job) then return false, "chef_supply_changed", true end
    local moved, moveReason
    if row.storage and SC.BaseWork then
        moved, moveReason = SC.BaseWork.withdrawFromStorage(actor,
            state.transfer, row.storage, row.container, item, tinSupply and {
                validate = function() return Tin.unprotected(actor, item, state.job) end,
            } or nil)
        if moved and not contains(U().inventory(actor), item) then
            return true, moveReason, false
        end
    else
        moved, moveReason = U().transferItemVerified(row.container,
            U().inventory(actor), item)
    end
    if moved and contains(U().inventory(actor), item) then
        if not recordSupply(state, row, item, tinSupply) then
            U().transferItemVerified(U().inventory(actor), row.container, item)
            return false, "chef_supply_receipt_unavailable", true end
        state.borrowed = state.borrowed or {}
        local recorded = false
        for _, entry in ipairs(state.borrowed) do
            if entry.item == item then recorded = true break end
        end
        if not recorded then
            state.borrowed[#state.borrowed + 1] = { item = item, source = row }
        end
        if state.job and state.job.target
            and (state.job.target.cookPhase == nil
                or state.job.target.cookPhase == "selected") then
            state.job.target.cookPhase = "supplies_withdrawn"
        end
    end
    return moved == true, moveReason, moved ~= true
end

local function queueAction(actor, state, job, action, phase)
    if not action or not ISTimedActionQueue or type(ISTimedActionQueue.add) ~= "function" then
        return false, "chef_native_action_missing", true
    end
    local originalComplete, originalStop = action.complete, action.stop
    action.complete = function(self)
        local completed = originalComplete(self)
        if completed == true then
            if phase == "combine" then state.nativeCommitted = true end
            state.actionResult = self.baseItem or self.item or true
            job.target.cookPhase = phase .. "_done"
            if self.baseItem and type(self.baseItem.getModData) == "function" then
                self.baseItem:getModData().SC_ChefJobId = job.id
                job.target.resultItemId = select(1, call(self.baseItem, "getID"))
            end
        else
            state.actionFailed = "chef_native_action_failed"
        end
        return completed
    end
    action.stop = function(self)
        state.actionFailed = "chef_native_action_interrupted"
        return originalStop(self)
    end
    state.action, state.actionResult, state.actionFailed = action, nil, nil
    state.actionAt = now()
    job.target.cookPhase = phase .. "_queued"
    local ok = pcall(ISTimedActionQueue.add, action)
    if not ok then
        state.action, job.target.cookPhase = nil, "failed"
        return false, "chef_native_queue_rejected", true
    end
    return true, "chef_" .. phase
end

local function waitAction(state, phase)
    if state.actionFailed then return false, state.actionFailed, true end
    if state.actionResult ~= nil then
        state.action = nil
        return true, phase .. "_done"
    end
    if not state.action or now() - state.actionAt > 90000 then
        return false, "chef_native_outcome_unknown", true
    end
    return true, "chef_" .. phase
end

local function queuePotPortions(actor, state, job)
    local capacity, reason, terminal = craftCapacity(actor, 3.5)
    if not capacity then return false, reason, terminal end
    if not ISHandcraftAction or not HandcraftLogic
        or not ISTimedActionQueue or type(getScriptManager) ~= "function"
        or not ArrayList then return false, "chef_portion_action_missing", true end
    local recipe = select(1, call(getScriptManager(), "getCraftRecipe", "Make2Bowls"))
    if not recipe then return false, "chef_portion_recipe_missing", true end
    local containers = ArrayList.new()
    containers:add(U().inventory(actor))
    local logic = HandcraftLogic.new(actor, nil, nil)
    if type(logic.findCraftSurface) == "function"
        and type(logic.setIsoObject) == "function" then
        logic:setIsoObject(state.craftSurface
            or logic:findCraftSurface(actor, 2))
    end
    logic:setContainers(containers)
    logic:setRecipeFromContextClick(recipe, state.resultItem)
    if logic:canPerformCurrentRecipe() ~= true then
        return false, "chef_portion_requirements_missing", true
    end
    local action = ISHandcraftAction.FromLogic(logic)
    if not action or type(action.performRecipe) ~= "function" then
        return false, "chef_portion_action_missing", true
    end
    local originalPerform, originalStop = action.performRecipe, action.stop
    action.performRecipe = function(self)
        local before = {}
        for _, item in ipairs(U().inventoryItems(U().inventory(actor), math.huge)) do
            before[item] = true
        end
        originalPerform(self)
        state.nativeCommitted = true
        local outputs = ArrayList.new()
        self.logic:getCreatedOutputItems(outputs)
        local generated = {}
        for index = 0, U().listSize(outputs) - 1 do
            generated[#generated + 1] = U().listGet(outputs, index)
        end
        if #generated < 3 then
            generated = {}
            for _, item in ipairs(U().inventoryItems(U().inventory(actor), math.huge)) do
                if not before[item] then generated[#generated + 1] = item end
            end
        end
        local portions, returnedPot = {}, nil
        for _, item in ipairs(generated) do
            local kind = U().itemType(item)
            if (kind == "Base.SoupBowl" or kind == "Base.SoupBowlClay"
                or kind == "Base.StewBowl" or kind == "Base.StewBowlClay"
                or kind == "Base.PastaBowl" or kind == "Base.PastaBowlClay")
                and Chef.isPrepared(item) then
                portions[#portions + 1] = item
            elseif kind == "Base.Pot" then
                returnedPot = item
            end
        end
        if #portions ~= 2 or not returnedPot
            or not contains(U().inventory(actor), portions[1])
            or not contains(U().inventory(actor), portions[2])
            or not contains(U().inventory(actor), returnedPot) then
            state.actionFailed = "chef_portion_outcome_unknown"
            return
        end
        for index, item in ipairs(portions) do
            local data = select(1, call(item, "getModData"))
            if data then
                data.SC_ChefJobId, data.SC_ChefPortionIndex = job.id, index
            end
        end
        if returnedPot then
            local data = select(1, call(returnedPot, "getModData"))
            if data then data.SC_ChefPotJobId = job.id end
        end
        state.portions, state.emptyPot, state.actionResult = portions, returnedPot, true
        job.target.cookPhase = "portions_ready"
        job.target.portionIndex = 1
    end
    action.stop = function(self)
        state.actionFailed = "chef_portion_action_interrupted"
        return originalStop(self)
    end
    state.action, state.actionResult, state.actionFailed = action, nil, nil
    state.actionAt, job.target.cookPhase = now(), "portion_queued"
    local accepted = pcall(ISTimedActionQueue.add, action)
    if not accepted then
        state.action = nil
        return false, "chef_portion_queue_rejected", true
    end
    return true, "chef_dividing_pot_meal"
end

local function breadKnife(item)
    if not item then return false end
    local usable = numeric(select(1, call(item, "getCondition")))
    if usable ~= nil and usable <= 0 then return false end
    return U().itemHasTag(item, "dullknife")
        or U().itemHasTag(item, "sharpknife")
        or U().itemHasTag(item, "meatcleaver")
end

local function fishKnife(item)
    if not breadKnife(item) then return false end
    return U().itemHasTag(item, "sharpknife")
        or U().itemHasTag(item, "meatcleaver")
end

local function sliceableFish(item)
    if not U().itemHasTag(item, "uncutfish") or not safeFood(item, true) then
        return false
    end
    if RecipeCodeOnTest and type(RecipeCodeOnTest.cutFish) == "function" then
        local okay, allowed = pcall(RecipeCodeOnTest.cutFish, item, nil)
        return okay and allowed == true
    end
    return true
end

local function queueSlices(actor, state, job, kind)
    local capacity, reason, terminal = craftCapacity(actor, 2)
    if not capacity then return false, reason, terminal end
    local bread = kind == "bread"
    local recipeName = bread and "SliceBread" or "SliceFillet"
    local outputKind = bread and "Base.BreadSlices" or "Base.FishFillet"
    local expected = bread and 3 or 2
    local input = bread and state.prepBread or state.prepFish
    if not ISHandcraftAction or not HandcraftLogic or not ISTimedActionQueue
        or type(getScriptManager) ~= "function" or not ArrayList then
        return false, "chef_" .. kind .. "_action_missing", true
    end
    local recipe = select(1, call(getScriptManager(), "getCraftRecipe", recipeName))
    if not recipe then return false, "chef_" .. kind .. "_recipe_missing", true end
    local inventory = U().inventory(actor)
    local containers = ArrayList.new()
    containers:add(inventory)
    local logic = HandcraftLogic.new(actor, nil, nil)
    if type(logic.findCraftSurface) == "function"
        and type(logic.setIsoObject) == "function" then
        logic:setIsoObject(state.craftSurface
            or logic:findCraftSurface(actor, 2))
    end
    logic:setContainers(containers)
    logic:setRecipeFromContextClick(recipe, input)
    if logic:canPerformCurrentRecipe() ~= true then
        return false, "chef_" .. kind .. "_requirements_missing", true
    end
    local action = ISHandcraftAction.FromLogic(logic)
    if not action or type(action.performRecipe) ~= "function" then
        return false, "chef_" .. kind .. "_action_missing", true
    end
    local originalPerform, originalStop = action.performRecipe, action.stop
    action.performRecipe = function(self)
        local before = {}
        for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
            before[item] = true
        end
        originalPerform(self)
        state.nativeCommitted = true
        local outputs = ArrayList.new()
        self.logic:getCreatedOutputItems(outputs)
        local slices = {}
        for index = 0, U().listSize(outputs) - 1 do
            local item = U().listGet(outputs, index)
            if U().itemType(item) == outputKind
                and contains(inventory, item) and not before[item]
                and safeFood(item, not bread) then slices[#slices + 1] = item end
        end
        if #slices == 0 then
            for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
                if not before[item] and U().itemType(item) == outputKind
                    and safeFood(item, not bread) then slices[#slices + 1] = item end
            end
        end
        if #slices ~= expected then
            state.actionFailed = "chef_" .. kind .. "_outcome_unknown"
            return
        end
        for _, item in ipairs(slices) do
            local data = select(1, call(item, "getModData"))
            if data then
                data.SC_ChefPrepJobId, data.SC_ChefPrepKind = job.id, kind
            end
        end
        if bread then
            state.baseItem = slices[1]
            job.target.baseItemId = select(1, call(slices[1], "getID"))
        else
            job.target.prepFish = false
        end
        state.actionResult = slices[1]
        job.target.cookPhase = kind .. "_sliced"
    end
    action.stop = function(self)
        state.actionFailed = "chef_" .. kind .. "_action_interrupted"
        return originalStop(self)
    end
    state.action, state.actionResult, state.actionFailed = action, nil, nil
    state.actionAt, job.target.cookPhase = now(), kind .. "_slice_queued"
    local accepted = pcall(ISTimedActionQueue.add, action)
    if not accepted then
        state.action = nil
        return false, "chef_" .. kind .. "_queue_rejected", true
    end
    return true, "chef_slicing_" .. kind
end

-- A pot of dry pasta is a native handcraft input for the evolved PastaPot
-- recipe. Keep the exact output identity so a reload never prepares it twice.
local function queuePastaBase(actor, state, job)
    local capacity, reason, terminal = craftCapacity(actor, 3.5)
    if not capacity then return false, reason, terminal end
    if not ISHandcraftAction or not HandcraftLogic or not ISTimedActionQueue
        or type(getScriptManager) ~= "function" or not ArrayList then
        return false, "chef_pasta_action_missing", true
    end
    local recipe = select(1, call(getScriptManager(), "getCraftRecipe",
        "PlacePastaInCookingPot2"))
    if not recipe then return false, "chef_pasta_recipe_missing", true end
    local inventory = U().inventory(actor)
    local containers = ArrayList.new()
    containers:add(inventory)
    local logic = HandcraftLogic.new(actor, nil, nil)
    if type(logic.findCraftSurface) == "function"
        and type(logic.setIsoObject) == "function" then
        logic:setIsoObject(state.craftSurface
            or logic:findCraftSurface(actor, 2))
    end
    logic:setContainers(containers)
    logic:setRecipeFromContextClick(recipe, state.baseItem)
    if logic:canPerformCurrentRecipe() ~= true then
        return false, "chef_pasta_requirements_missing", true
    end
    local action = ISHandcraftAction.FromLogic(logic)
    if not action or type(action.performRecipe) ~= "function" then
        return false, "chef_pasta_action_missing", true
    end
    local originalPerform, originalStop = action.performRecipe, action.stop
    action.performRecipe = function(self)
        local before = {}
        for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
            before[item] = true
        end
        originalPerform(self)
        state.nativeCommitted = true
        local outputs = ArrayList.new()
        self.logic:getCreatedOutputItems(outputs)
        local prepared
        for index = 0, U().listSize(outputs) - 1 do
            local item = U().listGet(outputs, index)
            if U().itemType(item) == state.spec.preparedBase
                and contains(inventory, item) and not before[item] then
                prepared = item
                break
            end
        end
        if not prepared then
            for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
                if not before[item]
                    and U().itemType(item) == state.spec.preparedBase then
                    prepared = item
                    break
                end
            end
        end
        if not prepared then
            state.actionFailed = "chef_pasta_outcome_unknown"
            return
        end
        local data = select(1, call(prepared, "getModData"))
        if not data then
            state.actionFailed = "chef_pasta_receipt_unavailable"
            return
        end
        data.SC_ChefPrepJobId, data.SC_ChefPrepKind = job.id, "pasta"
        state.baseItem, state.actionResult = prepared, prepared
        job.target.baseItemId = select(1, call(prepared, "getID"))
        job.target.cookPhase = "pasta_prepared"
    end
    action.stop = function(self)
        state.actionFailed = "chef_pasta_action_interrupted"
        return originalStop(self)
    end
    state.action, state.actionResult, state.actionFailed = action, nil, nil
    state.actionAt, job.target.cookPhase = now(), "pasta_prep_queued"
    local accepted = pcall(ISTimedActionQueue.add, action)
    if not accepted then
        state.action = nil
        return false, "chef_pasta_queue_rejected", true
    end
    return true, "chef_preparing_pasta"
end

local function countPrepared(scan)
    local seen, count = {}, 0
    for _, row in ipairs(storageDestinations(scan)) do
        if not seen[row.container] then
            seen[row.container] = true
            for _, item in ipairs(U().inventoryItems(row.container, 500)) do
                if Chef.isPrepared(item) then count = count + 1 end
            end
        end
    end
    return count
end

function Chef.ensureFireCleanup(actor, resident)
    if not resident or resident.duty ~= true then return false end
    local base = SC.BaseLife.active()
    if base and base.chefOwnedHeat then
        local owned = base.chefOwnedHeat
        local current = owned.jobId and SC.BaseLife.job(owned.jobId)
        local minute = Heat and Heat.gameMinute()
        local overdue = owned.deadline and minute and minute >= owned.deadline
        if not current or owned.retired or overdue then
            for _, job in ipairs(base.jobs) do
                if job.type == "cook" and job.target and job.target.outdoorCleanup
                    and job.state ~= "completed" and job.state ~= "cancelled" then
                    return false, "chef_fire_cleanup_pending"
                end
            end
            local owner = U().idOf(actor)
            return SC.BaseLife.enqueueJob({ type = "cook", priority = 5,
                assignedId = owner, target = { outdoorCleanup = true } })
        end
    end
    if base and Heat and base.chefOwnedOvens and #base.chefOwnedOvens > 0 then
        local scheduled = {}
        for _, job in ipairs(base.jobs) do
            if job.type == "cook" and job.target and job.target.ovenCleanup then
                scheduled[job.target.ovenCleanup] = true
            end
        end
        local record = Heat.ovenCleanupCandidate(base, scheduled)
        if record then
            return SC.BaseLife.enqueueJob({ type = "cook", priority = 5,
                target = { ovenCleanup = record.station.objectId } })
        end
    end
    return false
end

function Chef.ensureAutomaticJob(actor, resident)
    if resident.role ~= "chef" or resident.duty ~= true then return false, "not_chef" end
    local base = SC.BaseLife.active()
    if not base then return false, "base_missing" end
    for index = #base.jobs, 1, -1 do
        local job = base.jobs[index]
        if job.type == "cook" and job.state ~= "completed" and job.state ~= "cancelled"
            and not SC.BaseLife.releaseGoneWorkerJob(job, index) then
            return false, "chef_job_pending"
        end
    end
    if (autoChecks[actor] or 0) > now() then
        return false, "chef_stock_check_cooldown"
    end
    local scan = campScan(base)
    if not scan.done then return false, "chef_scan_pending" end
    autoChecks[actor] = now() + 5000
    if #storageDestinations(scan) == 0 then return false, "chef_food_storage_unavailable" end
    local residents = 0
    for _, row in ipairs(SC.BaseLife.summary().residentRows or {}) do
        if row.duty == true then residents = residents + 1 end
    end
    if countPrepared(scan) >= residents then return false, "chef_stock_ready" end
    return SC.BaseLife.enqueueJob({ type = "cook", priority = 1,
        assignedId = U().idOf(actor), target = { manual = false } })
end

function Chef.requestMeal(actor, player)
    local id = U().idOf(actor)
    local resident = SC.BaseLife.resident(id)
    local base = SC.BaseLife.active()
    if not resident or resident.role ~= "chef" or resident.duty ~= true then
        return false, "chef_not_on_duty"
    end
    if not base or not player or not SC.BaseLife.isInside(player) then
        return false, "chef_player_not_at_camp"
    end
    for _, job in ipairs(base.jobs or {}) do
        if job.type == "cook" and job.assignedId == id and job.target
            and job.target.manual == true and job.state ~= "cancelled" then
            return false, "chef_meal_already_requested"
        end
    end
    return SC.BaseLife.enqueueJob({ type = "cook", priority = 5,
        assignedId = id, target = { manual = true } })
end

local function stateFor(actor, job)
    local state = states[actor]
    if state and state.jobId ~= job.id then state = nil end
    if not state then
        state = { jobId = job.id, phase = "select", transfer = {},
            borrowed = {}, recovered = job.target and job.target.cookPhase ~= nil
                and job.target.cookPhase ~= "selected" }
        states[actor] = state
    end
    state.job = job
    return state
end

local function itemId(item)
    return item and select(1, call(item, "getID")) or nil
end

local function ownsCook(actor, job)
    return SC.BaseLife.job(job.id) == job and (job.reservedBy or job.assignedId) == U().idOf(actor)
end

local function restoredOwnedOven(job, scan)
    if job.target.ownOven ~= true then return nil, true end
    if job.target.ownedOven then
        local exact = SC.BaseLife.resolveObject(job.target.ownedOven)
        for _, oven in ipairs(scan.ovens) do
            if oven == exact then return oven, true end
        end
        return nil, false
    end
    local x, y, z = job.target.ownedOvenX, job.target.ownedOvenY,
        job.target.ownedOvenZ
    local matches = {}
    for _, oven in ipairs(scan.ovens) do
        local square = select(1, call(oven, "getSquare"))
        if x ~= nil and y ~= nil and z ~= nil and square
            and select(1, call(square, "getX")) == x
            and select(1, call(square, "getY")) == y
            and select(1, call(square, "getZ")) == z then
            matches[#matches + 1] = oven
        elseif x == nil and #scan.ovens == 1 then
            -- A legacy receipt can name its stove only when there is one.
            matches[#matches + 1] = oven
        end
    end
    return #matches == 1 and matches[1] or nil, #matches == 1
end

local function itemTagged(item, job)
    local data = item and select(1, call(item, "getModData"))
    return type(data) == "table" and data.SC_ChefJobId == job.id
end

local function findInventoryItem(container, predicate)
    for _, item in ipairs(U().inventoryItems(container, math.huge)) do
        if predicate(item) then return item end
    end
    return nil
end

local function rebindSource(rows, origin)
    if not origin then return nil end
    if origin.carried then return { carried = true } end
    if origin.storageId ~= nil and SC.BaseLife.storage then
        local storage = SC.BaseLife.storage(origin.storageId)
        local container = storage and SC.BaseLife.resolveContainer(storage)
        local object = storage and SC.BaseLife.resolveObject(storage)
        if container and object then return { storage = storage, container = container, object = object } end
    end
    local source
    for _, row in ipairs(rows) do
        local x, y, z = U().position(row.object)
        local index = select(1, call(row.object, "getObjectIndex"))
        if origin.storageId ~= nil and row.storage and row.storage.id == origin.storageId then
            source = source or row
        elseif origin.storageId == nil and not row.carried and x == origin.x and y == origin.y and z == origin.z
            and (origin.index == nil or index == origin.index) then
            if source then return nil, "chef_supply_source_ambiguous" end
            source = row
        end
    end
    return source
end

local function rebindSupplies(actor, state, job, rows)
    local receipts = job.target.chefSupplies
    if type(receipts) ~= "table" then return true end
    local byToken = {}
    local wanted = {}
    for _, receipt in ipairs(receipts) do wanted[receipt.token] = true end
    state.unresolvedSupplies = {}
    for _, item in ipairs(U().inventoryItems(U().inventory(actor), math.huge)) do
        local data = select(1, call(item, "getModData"))
        local token = type(data) == "table" and data.SC_ChefSupplyReceipt
        if token and wanted[token] then
            if byToken[token] then
                state.unresolvedSupplies[item] = true
                state.unresolvedSupplies[byToken[token]] = true
                return false, "chef_supply_receipt_conflict"
            end
            byToken[token] = item
        end
    end
    state.borrowed = {}
    for _, receipt in ipairs(receipts) do
        local item = byToken[receipt.token]
        local source, problem
        if item or receipt.oldId ~= nil and receipt.oldId == job.target.baseItemId then
            source, problem = rebindSource(rows, receipt.source)
        end
        if receipt.oldId ~= nil and receipt.oldId == job.target.baseItemId then
            -- The recipe can replace the vessel, so its original item need not
            -- survive in hand for the source receipt to rebind on reload.
            state.baseRow = source
        end
        if item then
            local id = itemId(item)
            if not id then return false, "chef_supply_identity_missing" end
            local old = receipt.oldId
            if job.target.baseItemId == old then job.target.baseItemId = id end
            if job.target.dryItemId == old then job.target.dryItemId = id end
            if job.target.ingredientId == old then job.target.ingredientId = id end
            for index, bowlId in ipairs(job.target.bowlIds or {}) do
                if bowlId == old then job.target.bowlIds[index] = id end
            end
            receipt.oldId = id
            if receipt.source and not receipt.source.carried then
                if problem then
                    state.unresolvedSupplies[item] = true
                    return false, problem
                end
                if source then
                    state.borrowed[#state.borrowed + 1] = {
                        item = item, source = source,
                    }
                else
                    -- The original container may have been removed while the
                    -- cook was unloaded. Keep this exact item with the cook
                    -- on cancellation instead of guessing another source.
                    state.unresolvedSupplies[item] = true
                end
            end
        end
    end
    return true
end

local function restoredOutdoor(job, state, predicate)
    if not Heat or not job.target.outdoorCooker then return nil end
    local cooker, reason = Heat.resolve(job.target.outdoorCooker)
    if not cooker then return false, reason end
    local item = findInventoryItem(cooker.container, predicate)
    if item then
        state.resultItem, state.cooker, state.phase = item, cooker, "wait_heat"
    else
        -- The same loaded cooker has already lost the exact dish. Never substitute.
        state.mealTaken, state.phase = true, "switch_off"
        job.target.mealTakenCleanup = true
        job.target.cookPhase = "meal_taken_cleanup"
    end
    return true
end

local function restoreReceipt(actor, player, state, job, scan, marked)
    local phase = job.target.cookPhase
    if phase == nil or phase == "selected" then return true end
    if phase == "stored" or phase == "served" or phase == "meal_taken" then
        -- These phases are written only after a verified delivery, or after
        -- someone else took the food out of the cooker. The recipient may have
        -- eaten a serving before the completed job is reconciled.
        return true, phase, false, true
    end
    if job.target.mealTakenCleanup == true
        or phase == "meal_taken_cleanup" then
        local oven, found = restoredOwnedOven(job, scan)
        if not found then return false, "chef_owned_oven_missing", true end
        state.mealTaken, state.ownOven, state.phase = true, oven, "switch_off"
        return true
    end
    local allSources = sources(scan, marked, nil, actor, job)
    local rebound, rebindReason = rebindSupplies(actor, state, job, allSources)
    if not rebound then return false, rebindReason, true end
    for _, spec in ipairs(recipes) do
        if (spec.id or spec.name) == job.target.recipe then
            state.spec, state.recipe, state.sources = spec,
                recipeByName(spec.name), allSources
            break
        end
    end
    if not state.spec or not state.recipe then
        return false, "chef_receipt_recipe_missing", true
    end
    local inventory = U().inventory(actor)
    if phase == "bread_slice_queued" or phase == "bread_sliced" then
        local slice = findInventoryItem(inventory, function(item)
            local data = select(1, call(item, "getModData"))
            return U().itemType(item) == "Base.BreadSlices"
                and type(data) == "table" and data.SC_ChefPrepJobId == job.id
                and data.SC_ChefPrepKind == "bread" and safeFood(item)
        end)
        if not slice then return false, "chef_bread_receipt_missing", true end
        state.baseItem, state.phase = slice, "select_ingredient"
        job.target.baseItemId = itemId(slice)
        job.target.cookPhase = "base_carried"
        return true
    end
    if phase == "pasta_prep_queued" or phase == "pasta_prepared" then
        local prepared = findInventoryItem(inventory, function(item)
            local data = select(1, call(item, "getModData"))
            return U().itemType(item) == state.spec.preparedBase
                and type(data) == "table" and data.SC_ChefPrepJobId == job.id
                and data.SC_ChefPrepKind == "pasta"
        end)
        if not prepared then return false, "chef_pasta_outcome_unknown", true end
        state.baseItem, state.phase = prepared, "select_ingredient"
        job.target.baseItemId = itemId(prepared)
        job.target.cookPhase = "base_carried"
        return true
    end
    local baseId = job.target.baseItemId
    local baseItem = findInventoryItem(inventory, function(item)
        return baseId ~= nil and itemId(item) == baseId
    end)
    if phase == "thawing_ingredient" then
        if not baseItem then return false, "chef_receipt_base_missing", true end
        local frozen = findInventoryItem(inventory, function(item)
            local data = select(1, call(item, "getModData"))
            return U().itemType(item) == state.spec.ingredient
                and type(data) == "table" and data.SC_ChefPrepJobId == job.id
                and data.SC_ChefPrepKind == "thaw"
        end)
        if not frozen then return false, "chef_thaw_receipt_missing", true end
        state.baseItem, state.frozenItem, state.phase = baseItem, frozen,
            "wait_thaw"
        return true
    end
    if phase == "fish_slice_queued" or phase == "fish_sliced" then
        if not baseItem then return false, "chef_receipt_base_missing", true end
        local fillet = findInventoryItem(inventory, function(item)
            local data = select(1, call(item, "getModData"))
            return U().itemType(item) == "Base.FishFillet"
                and type(data) == "table" and data.SC_ChefPrepJobId == job.id
                and data.SC_ChefPrepKind == "fish" and safeFood(item, true)
        end)
        if not fillet then return false, "chef_fish_receipt_missing", true end
        state.baseItem, state.phase = baseItem, "select_ingredient"
        job.target.prepFish = false
        job.target.cookPhase = "base_carried"
        return true
    end
    if string.find(tostring(phase), "prep_venison_", 1, true) == 1 then
        if not baseItem then return false, "chef_receipt_base_missing", true end
        state.baseItem, state.heatPurpose = baseItem, "ingredient"
        local function preparedVenison(item)
            local data = select(1, call(item, "getModData"))
            return U().itemType(item) == "Base.Venison"
                and type(data) == "table" and data.SC_ChefPrepJobId == job.id
                and data.SC_ChefPrepKind == "venison"
        end
        local ingredient = findInventoryItem(inventory, preparedVenison)
        if ingredient then
            state.resultItem = ingredient
            if select(1, call(ingredient, "isCooked")) == true then
                if not safeFood(ingredient) then
                    return false, "chef_venison_not_safe", true
                end
                if job.target.ownOven == true then
                    local oven, found = restoredOwnedOven(job, scan)
                    if not found then return false, "chef_owned_oven_missing", true end
                    state.ownOven = oven
                end
                state.phase = "switch_off"
                return true
            end
            if job.target.ownOven == true then
                local oven, found = restoredOwnedOven(job, scan)
                if not found then return false, "chef_owned_oven_missing", true end
                state.ownOven = oven
            end
            state.phase = "heat"
            return true
        end
        local outdoor, reason = restoredOutdoor(job, state, preparedVenison)
        if outdoor ~= nil then return outdoor, reason, not outdoor end
        for _, oven in ipairs(scan.ovens) do
            local container = select(1, call(oven, "getContainer"))
            ingredient = findInventoryItem(container, preparedVenison)
            if ingredient then
                state.resultItem, state.cooker, state.phase = ingredient,
                    { object = oven, container = container }, "wait_heat"
                if job.target.ownOven == true then
                    local owned, found = restoredOwnedOven(job, scan)
                    if not found or owned ~= oven then
                        return false, "chef_owned_oven_mismatch", true end
                    state.ownOven = owned
                end
                return true
            end
        end
        for _, fire in ipairs(scan.fires) do
            ingredient = findInventoryItem(fire.container, preparedVenison)
            if ingredient then
                state.resultItem, state.cooker, state.phase = ingredient,
                    fire, "wait_heat"
                return true
            end
        end
        return false, "chef_venison_receipt_missing", true
    end
    local result = findInventoryItem(inventory, function(item)
        return itemTagged(item, job)
    end)
    state.bowls = {}
    for _, bowlId in ipairs(job.target.bowlIds or {}) do
        local bowl = findInventoryItem(inventory, function(item)
            return itemId(item) == bowlId
        end)
        if bowl then state.bowls[#state.bowls + 1] = bowl end
    end
    if phase == "base_carried" or phase == "dry_carried"
        or phase == "ingredients_carried"
        or phase == "bowl_1_carried" or phase == "bowl_2_carried"
        or phase == "bowls_carried"
        or phase == "fill_pot_queued" or phase == "fill_pot_done" then
        if not baseItem then return false, "chef_receipt_base_missing", true end
        state.baseItem = baseItem
        if phase == "base_carried" or phase == "fill_pot_queued"
            or phase == "fill_pot_done" or phase == "dry_carried" then
            if state.spec.dry and U().itemType(baseItem) == state.spec.preparedBase then
                state.phase = "select_ingredient"
            elseif phase == "dry_carried" then
                state.dryItem = findInventoryItem(inventory, function(item)
                    return itemId(item) == job.target.dryItemId
                end)
                if not state.dryItem then return false, "chef_dry_receipt_missing", true end
                state.phase = "prepare_pasta"
            else
                state.phase = waterRequired(state.spec) > 0 and "fill_pot"
                    or "select_ingredient"
            end
            return true
        end
        local ingredientId = job.target.ingredientId
        state.ingredient = findInventoryItem(inventory, function(item)
            return ingredientId ~= nil and itemId(item) == ingredientId
        end)
        if not state.ingredient then return false, "chef_receipt_ingredient_missing", true end
        state.phase = state.spec.portioned and #state.bowls < 2
            and "select_bowls" or "combine"
        return true
    end
    if phase == "portion_queued" or phase == "portions_ready"
        or phase == "portion_1_delivered" or phase == "portions_delivered" then
        local first, second
        local pot, potContainer
        local containers = { inventory }
        if player then containers[#containers + 1] = U().inventory(player) end
        for _, row in ipairs(scan.containers) do
            containers[#containers + 1] = row.container
        end
        for _, container in ipairs(containers) do
            for _, item in ipairs(U().inventoryItems(container, math.huge)) do
                if itemTagged(item, job) and Chef.isPrepared(item) then
                    local data = select(1, call(item, "getModData"))
                    if data.SC_ChefPortionIndex == 1 then first = item end
                    if data.SC_ChefPortionIndex == 2 then second = item end
                end
                local data = select(1, call(item, "getModData"))
                if data and data.SC_ChefPotJobId == job.id then
                    pot, potContainer = item, container
                end
            end
        end
        if (phase == "portion_queued" or phase == "portions_ready")
            and (not first or not second) then
            return false, "chef_portion_outcome_unknown", true
        end
        if phase == "portion_1_delivered" and not second then
            return false, "chef_portion_outcome_unknown", true
        end
        -- An already delivered serving can legitimately have been consumed.
        -- Keep its slot so the remaining serving remains number two.
        state.portions, state.portionCount = { [1] = first, [2] = second }, 2
        state.emptyPot = pot
        if phase == "portions_delivered" then
            if not pot then return false, "chef_pot_receipt_missing", true end
            if potContainer ~= inventory then
                return true, "stored", false, true
            end
            state.phase = "return_pot"
            return true
        end
        state.portionIndex = phase == "portion_1_delivered" and 2 or 1
        state.resultItem = state.portions[state.portionIndex]
        if not contains(inventory, state.resultItem) then
            return false, "chef_portion_delivery_unknown", true
        end
        state.phase = "deposit"
        return true
    end
    if phase == "combine_queued" or phase == "combine_done"
        or phase == "needs_heat" or phase == "ready"
        or phase == "oven_on_queued" or phase == "oven_on_done"
        or phase == "oven_off_queued" or phase == "oven_off_done" then
        if not result then return false, "chef_native_outcome_unknown", true end
        state.resultItem = result
        state.phase = state.spec.hot and (Chef.isPrepared(result)
            and (state.spec.portioned and "portion" or "deposit")
            or "heat") or "deposit"
        if job.target.ownOven == true then
            local oven, found = restoredOwnedOven(job, scan)
            if not found then return false, "chef_owned_oven_missing", true end
            state.ownOven = oven
            if state.ownOven then
                state.heatInterrupted = state.phase == "heat"
                state.phase = "switch_off"
            end
        end
        if job.target.ownsOutdoorHeat == true and state.phase ~= "heat" then
            state.phase = "switch_off"
        end
        return true
    end
    if phase == "heating" then
        local outdoor, reason = restoredOutdoor(job, state, function(item) return itemTagged(item, job) end)
        if outdoor ~= nil then return outdoor, reason, not outdoor end
        for _, oven in ipairs(scan.ovens) do
            local container = select(1, call(oven, "getContainer"))
            local found = findInventoryItem(container, function(item)
                return itemTagged(item, job)
            end)
            if found then
                state.resultItem, state.cooker = found,
                    { object = oven, container = container }
                if job.target.ownOven == true then
                    local owned, foundOwned = restoredOwnedOven(job, scan)
                    if not foundOwned or owned ~= oven then
                        return false, "chef_owned_oven_mismatch", true end
                    state.ownOven = owned
                end
                state.phase = "wait_heat"
                return true
            end
        end
        for _, fire in ipairs(scan.fires) do
            local found = findInventoryItem(fire.container, function(item)
                return itemTagged(item, job)
            end)
            if found then
                state.resultItem, state.cooker, state.phase =
                    found, fire, "wait_heat"
                return true
            end
        end
        return false, "chef_heating_receipt_missing", true
    end
    return false, "chef_restart_needs_recovery", true
end

-- Outdoor heating shares the cooking job, exact stock sources and meal receipts.
local function poweredCooker(scan, job)
    for _, oven in ipairs(scan.ovens) do
        local reserved = Heat and Heat.ovenOccupied(oven, job and job.id)
            or SC.Preserve and type(SC.Preserve.ovenReserved) == "function"
                and SC.Preserve.ovenReserved(oven)
        local container = not reserved and select(1, call(oven, "getContainer"))
        if container and select(1, call(container, "isPowered")) == true then
            return { object = oven, container = container }
        end
    end
end

local function heatSupplies(actor, job)
    local rows = { { container = U().inventory(actor), object = actor, carried = true } }
    for _, storage in ipairs(SC.BaseLife.storageRows(nil, true)) do
        local container, object = SC.BaseLife.resolveContainer(storage), SC.BaseLife.resolveObject(storage)
        if container and object then rows[#rows + 1] = { container = container, object = object, storage = storage } end
    end
    local matches = { stones = {}, fuels = {} }
    local names = { "stone", "fuel", "plank", "stick", "igniter", "tinder", "petrol" }
    local seen, stoneStock = {}, {}
    for _, row in ipairs(rows) do
        for _, item in ipairs(U().inventoryItems(row.container, 500)) do
            if not seen[item] and withdrawalAllowed(row, item, job) then
                seen[item] = true
                local protected
                if SC.WorkTransport and SC.WorkTransport.foreignProtected then
                    protected = SC.WorkTransport.foreignProtected(item, actor, nil, job.id)
                elseif SC.PersonalItems and SC.PersonalItems.isProtected then
                    protected = SC.PersonalItems.isProtected(item, actor, "chef_fire", nil, job.id)
                end
                if not protected then
                    for _, kind in ipairs(names) do
                        if Heat.supplyKind(item, kind) then
                            local candidate = { item = item, row = row }
                            if kind == "stone" and #matches.stones < 3 then
                                local used = stoneStock[row] or 0
                                if not row.storage or used < SC.BaseLife.availableCountExact(row.storage, U().itemType(item)) then
                                    matches.stones[#matches.stones + 1] = candidate
                                    stoneStock[row] = used + 1
                                end
                            elseif kind == "fuel" and #matches.fuels < 32 then
                                local minutes = Heat.duration(item)
                                if minutes > 0 then
                                    candidate.minutes = minutes
                                    matches.fuels[#matches.fuels + 1] = candidate
                                end
                            elseif not matches[kind] then
                                matches[kind] = candidate
                            end
                        end
                    end
                end
            end
        end
    end
    return matches
end

local function starter(supplies, state, needsFuel)
    if supplies.plank and supplies.stick and not (state.failedFireStarts or {}).kindling then
        local reusable = needsFuel and supplies.fuels[1] and supplies.fuels[1].item == supplies.stick.item
        if not reusable or #supplies.fuels > 1 then
            return { method = "kindling", supplies.plank, supplies.stick }
        end
    end
    if supplies.igniter and supplies.tinder and not (state.failedFireStarts or {}).tinder then
        return { method = "tinder", supplies.igniter, supplies.tinder }
    end
    if supplies.igniter and supplies.petrol and not (state.failedFireStarts or {}).petrol then
        return { method = "petrol", supplies.igniter, supplies.petrol }
    end
end

local function heaterFeasible(cooker, supplies, state)
    if Heat.propane(cooker) then
        return select(1, call(cooker.object, "hasFuel")) == true, "chef_propane_needed"
    end
    local needFuel = Heat.fuel(cooker) <= 0
    if needFuel and #supplies.fuels == 0 then return false, "chef_fire_fuel_missing" end
    if not Heat.lit(cooker) and not starter(supplies, state, needFuel) then
        return false, "chef_fire_ignition_missing"
    end
    return true
end

local function outdoorPlan(actor, state, job, scan)
    if not Heat then return nil end
    local nativeReady = SC.NativeActions and SC.NativeActions.startCampFireAction
    if SC.BaseLife.outdoorNightRestricted() then return nil, "chef_outdoor_night" end
    if Heat.raining() then return nil, "chef_outdoor_rain" end
    local base = SC.BaseLife.active()
    if state.fireSurvey ~= scan or state.fireSpot ~= base.cookSpot then
        state.fireSurvey, state.fireSpot = scan, base.cookSpot
        state.fireGround, state.fireGroundIndex, state.fireSkipped = nil, nil, {}
    end
    local current = now()
    if not state.fireSupplyAt or current - state.fireSupplyAt >= 1500 then
        state.fireSupply, state.fireSupplyAt = heatSupplies(actor, job), current
    end
    local supplies = state.fireSupply
    local function inspect(cooker)
        local safe, why = Heat.safeFixture(cooker.square)
        if not safe then return nil, why end
        if state.fireSkipped[cooker.object] or not Heat.current(cooker) then return nil, "chef_cooker_unreachable" end
        if not nativeReady and not Heat.working(cooker) then return nil end
        local ready, message = heaterFeasible(cooker, supplies, state)
        if not ready then return nil, message end
        return { cooker = cooker, square = cooker.square, supplies = supplies }
    end
    local function build(square)
        if not nativeReady then return nil end
        local safe, why = Heat.safeBuild(square)
        if not safe then return nil, why end
        if #supplies.stones < 3 then return nil, "chef_fire_stones_missing" end
        if #supplies.fuels == 0 then return nil, "chef_fire_fuel_missing" end
        if not starter(supplies, state, true) then return nil, "chef_fire_ignition_missing" end
        return { square = square, supplies = supplies }
    end
    local built, builtReason = Heat.resolve(base.chefBuiltHeat)
    if base.chefBuiltHeat and not built and builtReason == "chef_cooker_replaced" then
        base.chefBuiltHeat = nil
    end
    if base.cookSpot then
        local square = Heat.square(base.cookSpot)
        if not square then return nil, "chef_cook_spot_unloaded" end
        local placed = Heat.onSquare(square)
        if placed then return inspect(placed) end
        if base.chefBuiltHeat then return nil, "chef_cook_spot_has_other_fire" end
        return build(square)
    end
    local blocker
    if not state.fireFixtures then state.fireFixtures = setmetatable({}, { __mode = "k" }) end
    if not state.fireFixtures[scan] then
        state.fireFixtures[scan] = Heat.sorted(actor, scan.fires, function(row) return row.square end)
    end
    for _, candidate in ipairs(state.fireFixtures[scan]) do
        local row = candidate.row
        if not built or row.object ~= built.object then
            local plan, why = inspect(row)
            if plan then return plan end
            blocker = blocker or why
        end
    end
    if built then return inspect(built) end
    if base.chefBuiltHeat then return nil, builtReason end
    if not nativeReady then return nil end
    if #supplies.stones < 3 then return nil, blocker or "chef_fire_stones_missing" end
    if #supplies.fuels == 0 then return nil, blocker or "chef_fire_fuel_missing" end
    if not starter(supplies, state, true) then return nil, blocker or "chef_fire_ignition_missing" end
    if not state.fireGround then
        state.fireGround = Heat.sorted(actor, scan.fireGround, function(square) return square end)
        state.fireGroundIndex = 1
    end
    local candidate = state.fireGround[state.fireGroundIndex]
    if not candidate then return nil, blocker or "chef_cook_site_unavailable" end
    local valid, why = build(candidate.row)
    if valid then return valid end
    state.fireGroundIndex = state.fireGroundIndex + 1
    return nil, "chef_cook_site_survey", why
end

local function retainFireEffect(state, operation, proof)
    if operation.adopted then return true end
    local job, base = state.job, SC.BaseLife.active()
    if not base or base ~= operation.base then return false end
    local exact = operation.reference
    if operation.action == "build_campfire" then
        exact = proof.object and Heat.identify({ kind = "campfire", object = proof.object })
        if not exact then return false end
        base.chefBuiltHeat = exact
        state.firePlan = nil
    elseif operation.willLight and exact then
        exact.jobId = job.id
        base.chefOwnedHeat = exact
        job.target.ownsOutdoorHeat = true
    elseif operation.willPutOut and exact and base.chefOwnedHeat
        and base.chefOwnedHeat.objectId == exact.objectId then
        base.chefOwnedHeat = nil
        job.target.ownsOutdoorHeat = nil
    end
    operation.adopted = true
    return true
end

local function releaseFireOperation(actor, state, reason)
    local operation = state.fireOperation
    if not operation then return true end
    local proof
    if operation.handle then
        local ok, why
        ok, why, proof = SC.NativeActions.cancelCampFireAction(actor, operation.handle, reason)
        if not ok then return false, why end
    end
    if proof and proof.achieved then
        Chef.pollOutdoorHeat(actor, true)
    else
        if not proof or not proof.uncertain then state.job.target.fireOp = nil end
        state.fireOperation = nil
    end
    return true
end

function Chef.pollOutdoorHeat(actor, alreadyCancelled)
    local state = states[actor]
    local operation = state and state.fireOperation
    if not operation then return false end
    local native, supervisor = SC.NativeActions, SC.ActionSupervisor
    local phase, reason, proof = native.campFireActionStatus(actor, operation.handle)
    if phase == "active" then return true, reason or "chef_fire_action_active" end
    local job = state.job
    local fulfilled = phase == "completed" and proof and proof.achieved == true
    if fulfilled then fulfilled = retainFireEffect(state, operation, proof) end
    if not alreadyCancelled and supervisor.isCurrent(operation.token) then
        if fulfilled then
            supervisor.transition(operation.token, "verifying")
            supervisor.complete(operation.token, reason or "chef_fire_action_complete", proof)
        else
            supervisor.fail(operation.token, reason or "chef_fire_action_failed", proof)
        end
    end
    state.fireOperation = nil
    state.fireOutcome = { action = operation.action, fulfilled = fulfilled == true,
        uncertain = (phase == "completed" and not fulfilled) or (proof and proof.uncertain == true),
        method = operation.method, reason = reason }
    if state.fireOutcome.uncertain then
        job.target.fireRecoveryRequired = true
        local base = SC.BaseLife.active()
        local owned = base and base.chefOwnedHeat
        if owned and owned.jobId == job.id then owned.retired = true end
    else
        job.target.fireOp = nil
    end
    if fulfilled then
        local inventory = U().inventory(actor)
        for _, item in ipairs(operation.items or {}) do
            if not contains(inventory, item) then
                local data = U().modData(item)
                local token = data and data.SC_ChefSupplyReceipt
                local receipts = job.target.chefSupplies or {}
                for index = #receipts, 1, -1 do
                    if token == receipts[index].token and receipts[index].heatSupply then
                        table.remove(receipts, index)
                        break
                    end
                end
                for index = #(state.borrowed or {}), 1, -1 do
                    if state.borrowed[index].item == item then table.remove(state.borrowed, index) end
                end
            end
        end
    end
    return false, reason
end

local function startFireOperation(actor, state, job, plan, spec)
    local base, supervisor, native = SC.BaseLife.active(), SC.ActionSupervisor, SC.NativeActions
    if not base or not supervisor or not native or not native.startCampFireAction then
        return false, "chef_outdoor_heat_unavailable", true
    end
    local reference = plan.cooker and Heat.identify(plan.cooker)
    if plan.cooker and not reference then return false, "chef_cooker_unidentified", true end
    local operation = {
        action = spec.action, square = plan.square, base = base, reference = reference,
        method = spec.method, willLight = spec.willLight, willPutOut = spec.willPutOut,
        items = spec.items,
    }
    local target = reference or Heat.point(plan.square)
    if not target then return false, "chef_cooker_unidentified", true end
    local token, denied = supervisor.begin(actor, {
        owner = "chef-heat", action = spec.action, priority = supervisor.Priority.WORK,
        targetKey = target.objectId or ("campfire:" .. target.x .. ":" .. target.y .. ":" .. target.z),
        targetLabel = "camp cooking fire", allowedActions = { [spec.action] = true },
        onCancel = function(_, reason) return releaseFireOperation(actor, state, reason) end,
    })
    if not token then return false, denied, false end
    operation.token = token
    if plan.cooker then
        local reserved, reason = supervisor.reserve(token, plan.cooker.object, "chef_cooker")
        if not reserved then supervisor.fail(token, reason); return false, reason, false end
    end
    if not plan.cooker or spec.willLight or spec.willPutOut then
        local reserved, reason = supervisor.reserve(token, base, "camp_cooking_fire")
        if not reserved then supervisor.fail(token, reason); return false, reason, false end
    end
    for _, item in ipairs(spec.items or {}) do
        local reserved, reason = supervisor.reserve(token, item, "chef_fire_supply")
        if not reserved then supervisor.fail(token, reason); return false, reason, false end
    end
    if not U().stop(actor) then supervisor.fail(token, "chef_fire_stop_failed"); return false, "chef_fire_stop_failed", false end
    local expected, why = supervisor.expectVisual(token, { action = spec.action })
    if expected then expected, why = supervisor.transition(token, "animating") end
    if not expected then supervisor.fail(token, why); return false, why, false end
    state.fireOperation = operation
    job.target.fireOp = spec.action
    job.target.fireX, job.target.fireY, job.target.fireZ = target.x, target.y, target.z
    spec.token, spec.square = token, plan.square
    spec.object, spec.campfire = plan.cooker and plan.cooker.object, plan.cooker and plan.cooker.fire
    local function valid(commitCheck)
        if state.fireOperation ~= operation or not supervisor.isCurrent(token)
            or SC.BaseLife.active() ~= base then return false, "chef_heat_owner_changed" end
        local actual = plan.cooker and Heat.current(plan.cooker)
        if plan.cooker and not actual then return false, "chef_cooker_replaced" end
        if not Heat.exactAt(plan.cooker or plan, actor) then return false, "chef_cooker_out_of_range" end
        if spec.willPutOut then
            return actual and base.chefOwnedHeat and base.chefOwnedHeat.objectId == reference.objectId,
                "chef_heat_owner_changed"
        end
        if base.cookSpot ~= state.fireSpot or SC.BaseLife.outdoorNightRestricted() or Heat.raining() then
            return false, "chef_heat_conditions_changed"
        end
        if plan.cooker then
            if spec.willLight and base.chefOwnedHeat and base.chefOwnedHeat.objectId ~= reference.objectId then
                return false, "chef_other_fire_owned"
            end
            return Heat.safeFixture(plan.square)
        end
        if base.chefBuiltHeat then return false, "chef_campfire_already_managed" end
        if commitCheck == true then return Heat.safeBuild(plan.square) end
        return Heat.safeFixture(plan.square)
    end
    spec.valid = valid
    spec.commit = function(effect)
        local eligible, reason = valid(true)
        if not eligible then return false, reason end
        local okay, issue = supervisor.markVisualVerified(token, { action = spec.action })
        if okay then okay, issue = supervisor.transition(token, "committing") end
        if not okay then return false, issue end
        local nativeProof
        local function observeEffect()
            local good, result, proof = effect()
            nativeProof = proof
            return good, result, proof
        end
        local committed, message, receipt = supervisor.commit(token, observeEffect, { action = spec.action })
        if committed and nativeProof and retainFireEffect(state, operation, nativeProof) then
            job.target.fireOp = nil
        end
        return committed, message, receipt
    end
    local accepted, reason, handle = native.startCampFireAction(actor, spec)
    operation.handle = handle
    if not accepted then
        if handle and not releaseFireOperation(actor, state, reason) then
            return true, "chef_fire_action_settling"
        end
        state.fireOperation = nil
        job.target.fireOp = nil
        supervisor.fail(token, reason)
        return false, reason or "chef_fire_action_refused", true
    end
    return true, reason or "chef_fire_action_started"
end

local function stageOutdoorSupply(actor, state, job, candidate)
    local taken, reason, terminal = take(actor, state, candidate.row, candidate.item)
    if not taken or not contains(U().inventory(actor), candidate.item) then
        return false, reason, terminal, taken
    end
    local data = U().modData(candidate.item)
    local token = data and data.SC_ChefSupplyReceipt
    for _, receipt in ipairs(job.target.chefSupplies or {}) do
        if token == receipt.token then receipt.heatSupply = true break end
    end
    return true
end

local function prepareOutdoor(actor, state, job, scan)
    if state.fireOperation then
        local active, reason = Chef.pollOutdoorHeat(actor)
        if active then return nil, true, reason end
    end
    local outcome = state.fireOutcome
    state.fireOutcome = nil
    if outcome and not outcome.fulfilled then
        if outcome.uncertain then return nil, false, "chef_fire_recovery_required", true end
        if outcome.method then
            state.failedFireStarts = state.failedFireStarts or {}
            state.failedFireStarts[outcome.method] = true
        else return nil, false, outcome.reason or "chef_fire_action_failed", true end
    end
    local plan = state.firePlan
    if plan and plan.cooker and not Heat.current(plan.cooker) then plan = nil end
    if not plan or state.fireSpot ~= SC.BaseLife.active().cookSpot then
        local reason
        plan, reason = outdoorPlan(actor, state, job, scan)
        if not plan then return nil, reason == "chef_cook_site_survey", reason, reason ~= "chef_cook_site_survey" end
        state.firePlan = plan
    end
    local cooker = plan.cooker
    if cooker and Heat.working(cooker) and (not SC.NativeActions or not SC.NativeActions.startCampFireAction) then
        return cooker
    end
    local setup = state.fireSetup
    if setup and setup.plan ~= plan then setup = nil end
    if not setup then
        local supplies = heatSupplies(actor, job)
        local task, materials, spec
        if not cooker then
            if #supplies.stones < 3 then return nil, false, "chef_fire_stones_missing", true end
            task, materials = "build_campfire", supplies.stones
            spec = { stones = { materials[1].item, materials[2].item, materials[3].item } }
        elseif Heat.propane(cooker) then
            if select(1, call(cooker.object, "hasFuel")) ~= true then return nil, false, "chef_propane_needed", true end
            if Heat.lit(cooker) then return cooker end
            task, materials, spec = "toggle_propane", {}, { willLight = true, desiredLit = true }
        else
            local fuel = Heat.fuel(cooker)
            local raw = numeric(call(state.resultItem, "getMinutesToCook")) or 15
            local needed = math.max(5, raw - (numeric(call(state.resultItem, "getCookingTime")) or 0) + 2)
            local selected
            if fuel < needed then
                local min, large
                for _, candidate in ipairs(supplies.fuels) do
                    local reservedForKindling = not Heat.lit(cooker) and supplies.plank and supplies.stick
                        and candidate.item == supplies.stick.item and #(supplies.fuels) > 1
                    if not reservedForKindling then
                        if fuel + candidate.minutes >= needed then
                            if not min or candidate.minutes < min.minutes then min = candidate end
                        elseif not large or candidate.minutes > large.minutes then large = candidate end
                    end
                end
                selected = min or large
            end
            if selected then
                task, materials = Heat.operation(cooker, "fuel"), { selected }
                spec = { item = selected.item, fuelAmt = selected.minutes }
            elseif fuel <= 0 then return nil, false, "chef_fire_fuel_missing", true
            elseif Heat.lit(cooker) then return cooker
            else
                materials = starter(supplies, state, false)
                if not materials then return nil, false, "chef_fire_ignition_missing", true end
                local first, second = materials[1].item, materials[2].item
                task = Heat.operation(cooker, materials.method)
                spec = { method = materials.method, willLight = true }
                if materials.method == "kindling" then
                    spec.plank, spec.stick = first, second
                else
                    spec.lighter, spec.item = first, second
                    if materials.method == "tinder" then spec.fuelAmt = Heat.duration(second) end
                end
            end
        end
        spec.action, spec.items = task, {}
        for _, candidate in ipairs(materials) do spec.items[#spec.items + 1] = candidate.item end
        setup = { plan = plan, materials = materials, spec = spec, next = 1 }
        state.fireSetup = setup
    end
    for index = setup.next, #setup.materials do
        local candidate = setup.materials[index]
        local carried, reason, terminal, handled = stageOutdoorSupply(actor, state, job, candidate)
        if not carried then
            if terminal then state.fireSetup, state.fireSupplyAt = nil, nil end
            return nil, handled == true, reason, terminal
        end
        setup.next = index + 1
    end
    local at, reason, terminal = approachOutdoor(actor, cooker or plan, "chef_tend_fire")
    if not at then
        if terminal and not state.fireSpot then
            if cooker then state.fireSkipped[cooker.object] = true
            else state.fireGroundIndex = (state.fireGroundIndex or 1) + 1 end
            state.firePlan, state.fireSetup = nil, nil
            return nil, true, "chef_cook_site_survey"
        end
        return nil, not terminal, reason, terminal
    end
    local accepted, why, failed = startFireOperation(actor, state, job, plan, setup.spec)
    if accepted or failed then state.fireSetup, state.fireSupplyAt = nil, nil end
    return nil, accepted, why, failed
end

local function selectRecipe(state, job, choice)
    local spec = choice.spec
    state.spec, state.recipe, state.sources = spec, choice.recipe, choice.sources
    state.baseRow, state.baseItem = choice.baseRow, choice.baseItem
    state.dryRow, state.dryItem = choice.dryRow, choice.dryItem
    state.prepBreadRow, state.prepBread = choice.breadRow, choice.bread
    state.prepKnifeRow, state.prepKnife = choice.knifeRow, choice.knife
    state.firePlan = choice.firePlan
    state.phase = choice.baseItem and "take_base" or "take_bread"
    job.target.recipe = spec.id or spec.name
    job.target.portioned = spec.portioned == true
    job.target.prepVenison = choice.cookIngredient
    job.target.prepFish = choice.sliceFish
    job.target.prepFrozen = choice.thawIngredient
    return true
end

local function chooseRecipe(actor, state, job, scan, marked)
    local allSources = sources(scan, marked, nil, actor, job)
    local fridgeReady = #storageDestinations(scan) > 0
    local missingTool
    local tinFallbacks = {}
    local availableBowls = 0
    for _, source in ipairs(allSources) do
        local count = 0
        for _, candidate in ipairs(U().inventoryItems(source.container, 500)) do
            if U().itemType(candidate) == "Base.Bowl" then count = count + 1 end
        end
        if source.storage then
            count = math.min(count, SC.BaseLife.availableCountExact(source.storage,
                "Base.Bowl"))
        end
        availableBowls = availableBowls + count
    end
    local first = 1
    if job.target.manual ~= true then
        local completed = SC.BaseLife.active().completed or {}
        local cooked = 0
        for _, row in ipairs(completed) do
            if row.type == "cook" then cooked = cooked + 1 end
        end
        first = (cooked % #recipes) + 1
    end
    local poweredOven, availableOutdoor, outdoorReason = poweredCooker(scan, job)
    if not poweredOven and fridgeReady and Heat then
        availableOutdoor, outdoorReason = outdoorPlan(actor, state, job, scan)
    end
    local heaterReady = poweredOven ~= nil or availableOutdoor ~= nil
    for offset = 0, #recipes - 1 do
        local index = ((first + offset - 1) % #recipes) + 1
        local spec = recipes[index]
        local heatReady = not spec.hot or ((not spec.portioned or availableBowls >= 2)
            and fridgeReady and heaterReady)
        -- When a meal cannot start, still inspect its safe ingredients. That
        -- lets us name a missing implement instead of blaming generic stock.
        if heatReady or fridgeReady then
            local recipe = recipeByName(spec.name)
            local filling, needsCookIngredient, needsSliceFish,
                needsThawIngredient = true, false, false, false
            local fishNeedsKnife = false
            if spec.ingredient then
                local _, available = bestItem(allSources, function(candidate)
                    return U().itemType(candidate) == spec.ingredient
                        and safeFood(candidate, spec.hot)
                end)
                filling = available ~= nil
                if not filling then
                    local _, frozen = bestItem(allSources, function(candidate)
                        return U().itemType(candidate) == spec.ingredient
                            and select(1, call(candidate, "isFrozen")) == true
                            and safeFood(candidate, spec.hot
                                or spec.id == "venison_sandwich", true)
                    end)
                    local cooked = frozen and select(1, call(frozen, "isCooked")) == true
                    if frozen and (spec.id ~= "venison_sandwich" or cooked
                        or heaterReady) then
                        filling, needsThawIngredient = true, true
                        needsCookIngredient = spec.id == "venison_sandwich"
                            and not cooked
                    end
                end
                if not filling and spec.id == "venison_sandwich" and heaterReady then
                    local _, raw = bestItem(allSources, function(candidate)
                        return U().itemType(candidate) == "Base.Venison"
                            and safeFood(candidate, true)
                            and select(1, call(candidate, "isCooked")) ~= true
                    end)
                    filling, needsCookIngredient = raw ~= nil, raw ~= nil
                end
                if not filling and (spec.id == "fish_soup"
                    or spec.id == "fish_stew") then
                    local _, wholeFish = bestItem(allSources, sliceableFish)
                    local _, knife = bestItem(allSources, fishKnife)
                    fishNeedsKnife = wholeFish ~= nil and knife == nil
                    filling, needsSliceFish = wholeFish ~= nil and knife ~= nil,
                        wholeFish ~= nil and knife ~= nil
                end
            elseif spec.name == "Sandwich" then
                local _, safeFilling = bestItem(allSources, function(candidate)
                    local kind = U().itemType(candidate)
                    return kind ~= "Base.Bread" and kind ~= "Base.BreadSlices"
                        and select(1, call(candidate, "getCategory")) == "Food"
                        and safeFood(candidate)
                end)
                filling = safeFilling ~= nil
            elseif spec.name == "Salad" or spec.name == "Soup"
                or spec.id == "stir_fry" or spec.id == "pasta" then
                local _, safeFilling = bestItem(allSources, function(candidate)
                    local kind = U().itemType(candidate)
                    return kind ~= spec.base and kind ~= "Base.Bowl"
                        and kind ~= "Base.Pot" and kind ~= "Base.Pasta"
                        and kind ~= "Base.Pan"
                        and (spec.name ~= "Soup" or (kind ~= "Base.Venison"
                            and not U().itemHasTag(candidate, "uncutfish")))
                        and select(1, call(candidate, "getCategory")) == "Food"
                        and safeFood(candidate, spec.hot)
                end)
                filling = safeFilling ~= nil
            end
            local dryRow, dryItem
            if spec.dry then
                dryRow, dryItem = bestItem(allSources, function(candidate)
                    return U().itemType(candidate) == spec.dry
                        and safeFood(candidate)
                end)
            end
            local row, item = bestItem(allSources, function(candidate)
                if U().itemType(candidate) ~= spec.base then return false end
                if waterRequired(spec) == 0 then return true end
                return usablePotFluid(candidate, waterRequired(spec))
            end)
            local breadRow, bread, knifeRow, knife
            if not item and spec.base == "Base.BreadSlices" then
                breadRow, bread = bestItem(allSources, function(candidate)
                    return U().itemType(candidate) == "Base.Bread"
                        and safeFood(candidate)
                end)
                knifeRow, knife = bestItem(allSources, breadKnife)
            end
            local basePresent
            if not item and spec.base ~= "Base.BreadSlices" then
                basePresent = select(2, bestItem(allSources, function(candidate)
                    return U().itemType(candidate) == spec.base
                end))
            end
            local possibleFilling = filling
            local preview = recipe and previewBase(spec, item, bread)
            if recipe and filling and preview
                and not (needsCookIngredient or needsSliceFish
                    or needsThawIngredient) then
                local _, usable = eligibleIngredient(recipe, actor, preview,
                    allSources, spec)
                filling = usable ~= nil
            elseif recipe and not preview then
                filling = false
            end
            if recipe and not missingTool and (not spec.dry or dryItem) then
                if fishNeedsKnife and item and heaterReady
                    and (not spec.portioned or availableBowls >= 2) then
                    missingTool = "knife"
                elseif possibleFilling then
                    local eligible = filling
                    if not item and spec.base ~= "Base.BreadSlices"
                        and type(instanceItem) == "function" then
                        local ok, substitute = pcall(instanceItem, spec.base)
                        if ok and substitute and not (needsCookIngredient
                            or needsSliceFish or needsThawIngredient) then
                            local _, candidate = eligibleIngredient(recipe, actor,
                                substitute, allSources, spec)
                            eligible = candidate ~= nil
                        end
                    end
                    if eligible then
                        if not item and not basePresent then
                            if bread and not knife then missingTool = "knife"
                            elseif spec.base == "Base.Bowl" then missingTool = "bowl"
                            elseif spec.base == "Base.Pot" then missingTool = "pot"
                            elseif spec.base == "Base.Pan" then missingTool = "pan" end
                        elseif spec.portioned and availableBowls < 2
                            and heaterReady then
                            missingTool = "bowl"
                        elseif spec.hot and not heaterReady
                            and (not spec.portioned or availableBowls >= 2) then
                            missingTool = "heat_source"
                        end
                    end
                end
            end
            if heatReady and recipe and (not spec.dry or dryItem)
                and ((row and item) or (bread and knife))
                and (waterRequired(spec) == 0
                    or usablePotFluid(item, waterRequired(spec)))
                and (filling or preview and not spec.ingredient) then
                local choice = { spec = spec, recipe = recipe, sources = allSources,
                    baseRow = row, baseItem = item, dryRow = dryRow, dryItem = dryItem,
                    breadRow = breadRow, bread = bread, knifeRow = knifeRow, knife = knife,
                    firePlan = (spec.hot or needsCookIngredient) and availableOutdoor or nil,
                    cookIngredient = needsCookIngredient, sliceFish = needsSliceFish,
                    thawIngredient = needsThawIngredient }
                if filling then return selectRecipe(state, job, choice) end
                tinFallbacks[#tinFallbacks + 1] = choice
            end
        end
    end
    for _, choice in ipairs(tinFallbacks) do
        if Tin.ingredient(actor, allSources, choice.recipe, choice.spec) then
            return selectRecipe(state, job, choice)
        end
    end
    if missingTool == "heat_source" and outdoorReason then
        return false, outdoorReason, outdoorReason ~= "chef_cook_site_survey"
    end
    return false, missingTool and "chef_tool_missing:" .. missingTool
        or "chef_recipe_supplies_missing", true
end

local function deposit(actor, state, job, scan)
    local item = state.resultItem
    if not item or not Chef.isPrepared(item) then return false, "chef_meal_not_safe", true end
    if job.target.manual == true and (state.portionIndex == nil
        or state.portionIndex == 1) then
        local player = state.player
        if not player or not SC.BaseLife.isInside(player) then
            return true, "chef_waiting_for_player"
        end
        local at, targets, accessReason = U().directInteractionAccess(actor, player)
        if not at then
            if accessReason == "no_interaction_targets" then
                return true, "chef_waiting_for_player_access"
            end
            local handled, reason = SC.Navigation.requestAny(actor, targets, "walk", {
                action = "chef_serve_player", targetSquare = U().squareOf(player),
                arrivalDistance = 0.35, requireSameSquare = true,
                continuousApproach = true,
            })
            return handled == true, reason, handled ~= true
        end
        local moved, reason = U().transferItemVerified(U().inventory(actor),
            U().inventory(player), item)
        if moved then
            job.target.cookPhase = "served"
            return true, "chef_meal_served", false, true
        end
        return false, reason, true
    end
    local destination
    for _, candidate in ipairs(storageDestinations(scan, item)) do
        local room = SC.WorkTransport and SC.WorkTransport.hasRoom
            and select(1, SC.WorkTransport.hasRoom(candidate.container, actor, item))
        if room ~= false then destination = candidate break end
    end
    if not destination then return true, "chef_waiting_for_food_storage" end
    local at, reason, terminal = approach(actor, destination.object, "chef_store_meal")
    if not at then return not terminal, reason, terminal end
    local moved, moveReason
    if destination.storage and SC.BaseWork then
        moved, moveReason = SC.BaseWork.depositToStorage(actor, state.transfer,
            destination.storage, destination.container, item)
    else
        moved, moveReason = U().transferItemVerified(U().inventory(actor),
            destination.container, item)
    end
    if moved and contains(destination.container, item) then
        job.target.cookPhase = "stored"
        return true, "chef_meal_stored", false, true
    end
    return moved == true, moveReason, moved ~= true
end

local function returnPot(actor, state, job, scan)
    local pot = state.emptyPot
    if not pot or U().itemType(pot) ~= "Base.Pot"
        or not contains(U().inventory(actor), pot) then
        return false, "chef_empty_pot_missing", true
    end
    local destination
    for _, category in ipairs({ "tools", "general", "food", "fresh_food" }) do
        for _, storage in ipairs(SC.BaseLife.depositStorageRows(category)) do
            local container, object = SC.BaseLife.resolveContainer(storage),
                SC.BaseLife.resolveObject(storage)
            if container and object and SC.BaseLife.storageAcceptsDeposit(storage,
                container) == true then
                destination = { container = container, object = object,
                    storage = storage }
                break
            end
        end
        if destination then break end
    end
    if not destination then
        local marked = markedContainerMap()
        for _, row in ipairs(scan.containers) do
            if marked[row.container] == nil and row.kind ~= "fridge"
                and row.kind ~= "freezer" then
                destination = row
                break
            end
        end
    end
    if not destination then return true, "chef_waiting_for_pot_storage" end
    local at, reason, terminal = approach(actor, destination.object,
        "chef_return_pot")
    if not at then return not terminal, reason, terminal end
    local moved, moveReason
    if destination.storage and SC.BaseWork then
        moved, moveReason = SC.BaseWork.depositToStorage(actor, state.transfer,
            destination.storage, destination.container, pot)
    else
        moved, moveReason = U().transferItemVerified(U().inventory(actor),
            destination.container, pot)
    end
    if moved and contains(destination.container, pot) then
        job.target.cookPhase = "stored"
        return true, "chef_pot_returned", false, true
    end
    return moved == true, moveReason, moved ~= true
end

local function ownedOutdoorHeat(job)
    local base = SC.BaseLife.active()
    local owned = base and base.chefOwnedHeat
    return owned and (owned.jobId == job.id or job.target.outdoorCleanup == true) and owned or nil
end

local function switchOffOutdoor(actor, state, job)
    if not Heat then return true end
    if state.fireOperation then
        local active, reason = Chef.pollOutdoorHeat(actor)
        if active then return false, true, reason end
    end
    local outcome = state.fireOutcome
    state.fireOutcome = nil
    if outcome and not outcome.fulfilled then
        return false, false, outcome.reason or "chef_fire_shutdown_failed", true
    end
    local owned = ownedOutdoorHeat(job)
    if not owned then return true end
    local base = SC.BaseLife.active()
    local cooker, reason = Heat.resolve(owned)
    if not cooker and reason ~= "chef_cooker_replaced" then
        return false, false, reason, true
    end
    if job.target.outdoorCleanup == true and cooker then
        local at, why, terminal = approachOutdoor(actor, cooker, "chef_recover_outdoor_heat")
        if not at then return false, not terminal, why, terminal end
        if owned.jobId then
            local meal = findInventoryItem(cooker.container, function(item)
                local data = U().modData(item)
                return data and (data.SC_ChefJobId == owned.jobId or data.SC_ChefPrepJobId == owned.jobId)
            end)
            if meal then
                local moved, issue = U().transferItemVerified(cooker.container, U().inventory(actor), meal)
                if not moved then return false, false, issue or "chef_outdoor_meal_recovery_failed", true end
                local data = U().modData(meal)
                if data then
                    data.SC_ChefJobId, data.SC_ChefPrepJobId = nil, nil
                end
            end
        end
    end
    if not cooker or not Heat.lit(cooker) then
        base.chefOwnedHeat = nil
        job.target.ownsOutdoorHeat = nil
        return true
    end
    if job.target.outdoorCleanup ~= true then
        for _, nextJob in ipairs(base.jobs) do
            local target = nextJob.target
            if nextJob ~= job and nextJob.type == "cook" and target and nextJob.state ~= "completed"
                and nextJob.state ~= "cancelled" and target.outdoorCooker
                and target.outdoorCooker.objectId == owned.objectId
                and (target.cookPhase == "heating" or target.cookPhase == "prep_venison_heating") then
                owned.jobId, owned.deadline = nextJob.id, nil
                target.ownsOutdoorHeat = true
                job.target.ownsOutdoorHeat = nil
                return true
            end
        end
    end
    if not state.mealTaken and not state.burnt and not state.heatInterrupted and not owned.deadline
        and job.target.outdoorCleanup ~= true then
        local minute = Heat.gameMinute()
        for _, nextJob in ipairs(base.jobs) do
            local target = nextJob.target
            if minute and nextJob ~= job and nextJob.state == "pending" and nextJob.type == "cook"
                and target and (target.cookPhase == "needs_heat" or target.cookPhase == "prep_venison_needs_heat")
                and target.outdoorCooker and target.outdoorCooker.objectId == owned.objectId then
                owned.jobId, owned.deadline = nextJob.id, minute + 30
                target.ownsOutdoorHeat = true
                job.target.ownsOutdoorHeat = nil
                return true
            end
        end
    end
    local at, why, terminal = approachOutdoor(actor, cooker, "chef_put_out_cooking_fire")
    if not at then return false, not terminal, why, terminal end
    local accepted, issue, failed = startFireOperation(actor, state, job,
        { cooker = cooker, square = cooker.square },
        { action = Heat.operation(cooker, "off"), willPutOut = true, desiredLit = false })
    return false, accepted, issue, failed
end

-- Commit earlier phases before starting the next one in the same tick.
local CookPhases = {}

local function shutDownOwnedOven(actor, state, job)
    local base = SC.BaseLife.active()
    local id = job.target.ovenCleanup
    local record = Heat.ownedOven(base, id)
    if not record then return true, "chef_oven_off", false, true end
    if state.action then
        local done, reason, terminal = waitAction(state, "oven_cleanup")
        if terminal then
            state.action, state.actionFailed = nil, nil
            return false, reason, true
        end
        return done, reason
    end
    local status = Heat.ovenReceipt(base, record)
    if not Heat.ownedOven(base, id) then return true, "chef_oven_off", false, true end
    if not status then return false, "chef_cooker_unloaded", true end
    if not Heat.ovenOrphaned(base, record) then return true, "chef_oven_reclaimed", false, true end
    local at, reason, terminal = approach(actor, status.object, "chef_turn_off_oven")
    if not at then return not terminal, reason, terminal end
    local action, why = Heat.toggleOven(actor, status.object, false, function(done, failure)
        if done or failure == "preserve_oven_already_set" then Heat.removeOwnedOven(base, record) end
    end, function()
        return SC.BaseLife.active() == base and SC.BaseLife.job(job.id) == job
            and job.reservedBy == U().idOf(actor) and Heat.ownedOven(base, id) == record
            and SC.BaseLife.resolveObject(record.station) == status.object
            and Heat.ovenOrphaned(base, record)
    end)
    if not action then return false, why, true end
    return queueAction(actor, state, job, action, "oven_cleanup")
end

local function updateCook(actor, baseState, job, player)
    if not job or job.type ~= "cook" then return false, "not_cook_job", true end
    if not SC.BaseLife.isInside(actor) then return false, "chef_outside_camp", true end
    job.target = type(job.target) == "table" and job.target or {}
    local state = stateFor(actor, job)
    state.player = player
    if job.target.ovenCleanup then return shutDownOwnedOven(actor, state, job) end
    if job.target.outdoorCleanup == true then
        local settled, handled, reason, terminal = switchOffOutdoor(actor, state, job)
        if settled then return true, "chef_outdoor_fire_out", false, true end
        return handled, reason, terminal
    end
    if job.target.fireRecoveryRequired then return false, "chef_fire_recovery_required", true end
    if job.target.fireOp and not state.fireOperation and not state.fireOutcome then
        -- Cold launch cannot replay an already attempted stock mutation. Read the
        -- actual fixture on its exact square and let the normal meal recovery run.
        local point = { x = job.target.fireX, y = job.target.fireY, z = job.target.fireZ }
        local square = point.x and point.y and point.z and Heat and Heat.square(point)
        if not square then return false, "chef_fire_recovery_unloaded", true end
        if job.target.fireOp == "build_campfire" and not Heat.onSquare(square) then
            return false, "chef_fire_recovery_required", true
        end
        job.target.fireOp = nil
    end
    -- An active recipe keeps its discovered stations until completion. A
    -- large camp must not pause cooking for a fresh floor survey every 12s.
    local scan = campScan(SC.BaseLife.active(), true)
    state.scan = scan
    if not scan.done then return true, "chef_scan_pending" end
    local marked = markedContainerMap()
    if state.phase == "select" and job.target.cookPhase ~= nil
        and job.target.cookPhase ~= "selected" then
        local restored, restoreReason, terminal, completed =
            restoreReceipt(actor, player, state, job, scan, marked)
        if completed then return true, restoreReason, false, true end
        if restored ~= true then
            state.recoveryIssue = restoreReason
            return false, restoreReason, terminal
        end
        state.recovered = false
        state.recoveryIssue = nil
    end
    if state.phase == "select" then
        local chosen, reason, terminal = chooseRecipe(actor, state, job, scan, marked)
        if not chosen then return reason == "chef_cook_site_survey", reason, terminal end
        job.target.cookPhase = "selected"
    end
    return CookPhases.prepareBase(actor, state, job, scan)
end

function CookPhases.prepareBase(actor, state, job, scan)
    if state.phase == "take_bread" then
        local taken, reason, terminal = take(actor, state,
            state.prepBreadRow, state.prepBread)
        if not taken or not contains(U().inventory(actor), state.prepBread) then
            return taken, reason, terminal
        end
        state.phase = "take_bread_knife"
    end
    if state.phase == "take_bread_knife" then
        local taken, reason, terminal = take(actor, state,
            state.prepKnifeRow, state.prepKnife)
        if not taken or not contains(U().inventory(actor), state.prepKnife) then
            return taken, reason, terminal
        end
        state.phase = "slice_bread"
    end
    if state.phase == "slice_bread" then
        local at, surface, terminal = approachCraftSurface(actor, scan)
        if not at then return not terminal, surface, terminal end
        state.craftSurface = surface
        local queued, reason, terminal = queueSlices(actor, state, job, "bread")
        if queued then state.phase = "wait_slice_bread" end
        return queued, reason, terminal
    end
    if state.phase == "wait_slice_bread" then
        local done, reason, terminal = waitAction(state, "bread_slice")
        if not done or not state.actionResult then return done, reason, terminal end
        state.phase = "select_ingredient"
        job.target.cookPhase = "base_carried"
    end
    if state.phase == "take_base" then
        local taken, reason, terminal = take(actor, state, state.baseRow, state.baseItem)
        if not taken or not contains(U().inventory(actor), state.baseItem) then
            return taken, reason, terminal
        end
        job.target.cookPhase = "base_carried"
        job.target.baseItemId = select(1, call(state.baseItem, "getID"))
        state.phase = waterRequired(state.spec) > 0 and "fill_pot"
            or "select_ingredient"
    end
    if state.phase == "fill_pot" then
        local fluid = select(1, call(state.baseItem, "getFluidContainer"))
        if not fluid then return false, "chef_pot_has_no_fluid_container", true end
        if select(1, call(fluid, "isTainted")) == true then
            return false, "chef_pot_water_tainted", true
        end
        if select(1, call(state.baseItem, "isTaintedWater")) == true then
            return false, "chef_pot_water_tainted", true
        end
        if not usablePotFluid(state.baseItem, waterRequired(state.spec)) then
            return false, "chef_pot_contains_non_water", true
        end
        if (numeric(select(1, call(fluid, "getAmount"))) or 0)
            >= waterRequired(state.spec) then
            state.phase = state.spec.dry and "take_dry" or "select_ingredient"
        else
            local water
            for _, source in ipairs(scan.water) do
                local amount = numeric(select(1, call(source, "getFluidAmount"))) or 0
                local tainted, known = call(source, "isTaintedWater")
                if amount >= waterRequired(state.spec) and known and tainted == false then
                    water = source
                    break
                end
            end
            if not water then return false, "chef_clean_water_missing", true end
            local at, reason, terminal = approach(actor, water, "chef_fill_pot")
            if not at then return not terminal, reason, terminal end
            if not ISTakeWaterAction then return false, "chef_water_action_missing", true end
            local queued, queueReason, failed = queueAction(actor, state, job,
                ISTakeWaterAction:new(actor, state.baseItem, water, false), "fill_pot")
            if queued then state.phase = "wait_fill_pot" end
            return queued, queueReason, failed
        end
    end
    if state.phase == "wait_fill_pot" then
        local done, reason, terminal = waitAction(state, "fill_pot")
        if done and state.actionResult then state.phase = "fill_pot" end
        return done, reason, terminal
    end
    if state.phase == "take_dry" then
        if not state.dryItem then
            state.dryRow, state.dryItem = bestItem(state.sources,
                function(candidate)
                    return U().itemType(candidate) == state.spec.dry
                        and safeFood(candidate)
                end)
        end
        if not state.dryItem then return false, "chef_dry_pasta_missing", true end
        local taken, reason, terminal = take(actor, state,
            state.dryRow, state.dryItem)
        if not taken or not contains(U().inventory(actor), state.dryItem) then
            return taken, reason, terminal
        end
        job.target.dryItemId = itemId(state.dryItem)
        job.target.cookPhase = "dry_carried"
        state.phase = "prepare_pasta"
    end
    if state.phase == "prepare_pasta" then
        local at, surface, terminal = approachCraftSurface(actor, scan)
        if not at then return not terminal, surface, terminal end
        state.craftSurface = surface
        local queued, reason, terminal = queuePastaBase(actor, state, job)
        if queued then state.phase = "wait_pasta" end
        return queued, reason, terminal
    end
    if state.phase == "wait_pasta" then
        local done, reason, terminal = waitAction(state, "pasta_prep")
        if not done or not state.actionResult then return done, reason, terminal end
        state.phase = "select_ingredient"
        job.target.cookPhase = "base_carried"
    end
    return CookPhases.prepareIngredients(actor, state, job, scan)
end

function Tin.open(actor, state, job, opening, needsOpener)
    local habit, carried = SC.NativeHabitActions, SC.NativeCarriedActions
    local item, tool = state.ingredient, nil
    if needsOpener then
        local row
        row, tool = Tin.opener(actor, state.sources)
        if not tool then return false, "chef_ingredient_missing", true end
        if not row.carried then
            local taken, reason, terminal = take(actor, state, row, tool, "opener")
            if not taken or not contains(U().inventory(actor), tool) then
                return taken, reason, terminal
            end
        end
    end
    -- Stock crafting can place the result before it removes the used input.
    local reserve = math.max(1, U().itemWeight(item))
    local fits, capacityReason, terminal = craftCapacity(actor, reserve)
    if not fits then return false, capacityReason, terminal end
    local inventory = U().inventory(actor)
    local inProgress = { actor = actor, inventory = inventory, item = item,
        kind = "open_tin", staged = {}, startedAt = now() }
    local commands = SC.Commands and SC.Commands.peek(actor)
    local serial = commands and commands.commandSerial
    function inProgress.onOpened(output)
        local data, opened = U().modData(item), U().modData(output)
        local token = data and data.SC_ChefSupplyReceipt
        if token and opened then
            for _, receipt in ipairs(job.target.chefSupplies) do
                if receipt.token == token then
                    receipt.oldId = itemId(output)
                    opened.SC_ChefSupplyReceipt = token
                    break
                end
            end
        end
        for _, loan in ipairs(state.borrowed) do
            if loan.item == item then loan.item = output end
        end
        state.ingredient = output
        job.target.ingredientId = itemId(output)
    end
    local started, reason = habit.startTin(inProgress, opening, tool, nil, function()
        local live = SC.Commands and SC.Commands.peek(actor)
        local record = SC.Registry and SC.Registry.byId(U().idOf(actor))
        local runtime = record and record.runtime or U().actorState(actor)
        local threat = runtime and (runtime.senses and runtime.senses.current or runtime.snapshot)
        return not inProgress.cancelled and ownsCook(actor, job) and SC.BaseLife.isInside(actor)
            and (not live or live.commandSerial == serial)
            and not (threat and ((threat.immediateCount or 0) > 0 or (threat.pressure or 0) >= 1.5))
            and not select(1, call(actor, "getVehicle"))
            and craftCapacity(actor, reserve)
            and SC.Needs.labelledTinRecipe(actor, item) == opening
            and Tin.unprotected(actor, item, job)
            and (not tool or SC.Needs.mealCanOpener(actor, tool) and Tin.unprotected(actor, tool, job))
    end)
    if not started then
        carried.restore(inProgress)
        return reason == "open_tin_queue_busy", reason, reason ~= "open_tin_queue_busy"
    end
    state.tinOpening = inProgress
    return true, "chef_open_tin"
end

function Tin.settle(state, cancel)
    local opening = state.tinOpening
    if not opening then return true end
    local carried = SC.NativeCarriedActions
    local queue = carried.queue(opening)
    if queue and queue.current == opening.timedAction then
        if not cancel and now() - opening.startedAt < 90000 then return nil, "chef_open_tin" end
        opening.cancelled = true
        carried.stopQueueAction(opening, opening.timedAction)
        if queue.current == opening.timedAction then return nil, "chef_open_tin" end
    end
    if not carried.restore(opening) then return nil, "chef_open_tin" end
    state.tinOpening = nil
    return opening.openedFood ~= nil or cancel, "chef_native_action_interrupted"
end

function CookPhases.prepareIngredients(actor, state, job, scan)
    if state.phase == "select_ingredient" then
        local row, item, reason = eligibleIngredient(state.recipe, actor,
            state.baseItem, state.sources, state.spec)
        if not item and job.target.prepFrozen == true then
            local frozenRow, frozen = bestItem(state.sources, function(candidate)
                return U().itemType(candidate) == state.spec.ingredient
                    and select(1, call(candidate, "isFrozen")) == true
                    and safeFood(candidate, state.spec.hot
                        or state.spec.id == "venison_sandwich", true)
            end)
            if frozen then
                state.frozenRow, state.frozenItem = frozenRow, frozen
                state.phase = "take_frozen_ingredient"
            end
        end
        if state.phase == "select_ingredient" and not item
            and job.target.prepFish == true then
            local fishRow, fish = bestItem(state.sources, sliceableFish)
            local knifeRow, knife = bestItem(state.sources, fishKnife)
            if fish and knife then
                state.prepFishRow, state.prepFish = fishRow, fish
                state.prepKnifeRow, state.prepKnife = knifeRow, knife
                state.phase = "take_whole_fish"
            end
        end
        if state.phase == "select_ingredient" and not item
            and job.target.prepVenison == true then
            row, item = bestItem(state.sources, function(candidate)
                return U().itemType(candidate) == "Base.Venison"
                    and select(1, call(candidate, "isCooked")) ~= true
                    and safeFood(candidate, true)
            end)
            if item then
                state.rawVenisonRow, state.rawVenison = row, item
                state.phase = "take_raw_venison"
            end
        end
        if state.phase == "select_ingredient" and not item then
            row, item = Tin.ingredient(actor, state.sources, state.recipe, state.spec)
            if not item then return false, reason, true end
        end
        if state.phase == "select_ingredient" then
            state.ingredientRow, state.ingredient = row, item
            state.sealedIngredient = SC.Needs and SC.Needs.labelledTinRecipe
                and SC.Needs.labelledTinRecipe(actor, item) ~= nil
            state.phase = "take_ingredient"
        end
    end
    if state.phase == "take_frozen_ingredient" then
        local taken, reason, terminal = take(actor, state,
            state.frozenRow, state.frozenItem)
        if not taken or not contains(U().inventory(actor), state.frozenItem) then
            return taken, reason, terminal
        end
        local data = select(1, call(state.frozenItem, "getModData"))
        if not data then return false, "chef_thaw_receipt_unavailable", true end
        data.SC_ChefPrepJobId, data.SC_ChefPrepKind = job.id, "thaw"
        state.phase, job.target.cookPhase = "wait_thaw", "thawing_ingredient"
        return true, "chef_ingredient_thawing"
    end
    if state.phase == "wait_thaw" then
        if not contains(U().inventory(actor), state.frozenItem) then
            return false, "chef_thaw_item_missing", true
        end
        if select(1, call(state.frozenItem, "isFrozen")) == true then
            return true, "chef_ingredient_thawing"
        end
        if not safeFood(state.frozenItem, state.spec.hot
            or state.spec.id == "venison_sandwich") then
            return false, "chef_thawed_food_unsafe", true
        end
        state.phase, job.target.cookPhase = "select_ingredient", "base_carried"
        job.target.prepFrozen = false
        return true, "chef_ingredient_thawed"
    end
    if state.phase == "take_whole_fish" then
        local taken, reason, terminal = take(actor, state,
            state.prepFishRow, state.prepFish)
        if not taken or not contains(U().inventory(actor), state.prepFish) then
            return taken, reason, terminal
        end
        state.phase = "take_fish_knife"
    end
    if state.phase == "take_fish_knife" then
        local taken, reason, terminal = take(actor, state,
            state.prepKnifeRow, state.prepKnife)
        if not taken or not contains(U().inventory(actor), state.prepKnife) then
            return taken, reason, terminal
        end
        state.phase = "slice_fish"
    end
    if state.phase == "slice_fish" then
        local at, surface, terminal = approachCraftSurface(actor, scan)
        if not at then return not terminal, surface, terminal end
        state.craftSurface = surface
        local queued, reason, terminal = queueSlices(actor, state, job, "fish")
        if queued then state.phase = "wait_slice_fish" end
        return queued, reason, terminal
    end
    if state.phase == "wait_slice_fish" then
        local done, reason, terminal = waitAction(state, "fish_slice")
        if not done or not state.actionResult then return done, reason, terminal end
        state.phase = "select_ingredient"
        job.target.cookPhase = "base_carried"
    end
    if state.phase == "take_raw_venison" then
        local taken, reason, terminal = take(actor, state,
            state.rawVenisonRow, state.rawVenison)
        if not taken or not contains(U().inventory(actor), state.rawVenison) then
            return taken, reason, terminal
        end
        local data = select(1, call(state.rawVenison, "getModData"))
        if not data then return false, "chef_venison_receipt_unavailable", true end
        data.SC_ChefPrepJobId, data.SC_ChefPrepKind = job.id, "venison"
        state.resultItem, state.heatPurpose = state.rawVenison, "ingredient"
        job.target.heatPurpose = "ingredient"
        job.target.cookPhase = "prep_venison_needs_heat"
        state.phase = "heat"
    end
    if state.phase == "take_ingredient" then
        local taken, reason, terminal = take(actor, state, state.ingredientRow,
            state.ingredient, state.sealedIngredient and "ingredient" or nil)
        if not taken or not contains(U().inventory(actor), state.ingredient) then
            return taken, reason, terminal
        end
        job.target.cookPhase = "ingredients_carried"
        state.phase = state.spec.portioned and "select_bowls" or "combine"
        job.target.ingredientId = select(1, call(state.ingredient, "getID"))
    end
    if state.phase == "select_bowls" then
        state.bowls = state.bowls or {}
        if #state.bowls >= 2 then
            state.phase = "combine"
            job.target.cookPhase = "bowls_carried"
        else
            local row, bowl = bestItem(state.sources, function(item)
                if U().itemType(item) ~= "Base.Bowl" then return false end
                for _, carried in ipairs(state.bowls) do
                    if carried == item then return false end
                end
                return true
            end)
            if not bowl then return false, "chef_soup_bowls_missing", true end
            state.bowlRow, state.bowlTarget = row, bowl
            state.phase = "take_bowl"
        end
    end
    if state.phase == "take_bowl" then
        local taken, reason, terminal = take(actor, state, state.bowlRow,
            state.bowlTarget)
        if not taken or not contains(U().inventory(actor), state.bowlTarget) then
            return taken, reason, terminal
        end
        state.bowls[#state.bowls + 1] = state.bowlTarget
        job.target.bowlIds = job.target.bowlIds or {}
        job.target.bowlIds[#job.target.bowlIds + 1] = itemId(state.bowlTarget)
        job.target.cookPhase = "bowl_" .. #state.bowls .. "_carried"
        state.bowlRow, state.bowlTarget = nil, nil
        state.phase = "select_bowls"
        return true, "chef_bowl_carried"
    end
    if state.phase == "combine" then
        if state.tinOpening then
            local settled, reason = Tin.settle(state, false)
            if not settled then return settled == nil, reason, settled == false end
        end
        if not contains(U().inventory(actor), state.baseItem)
            or not contains(U().inventory(actor), state.ingredient) then
            return false, "chef_ingredients_lost", true
        end
        if not ISAddItemInRecipe or type(ISAddItemInRecipe.new) ~= "function" then
            return false, "chef_recipe_action_missing", true
        end
        if SC.Needs and SC.Needs.labelledTinRecipe then
            local opening, needsOpener = SC.Needs.labelledTinRecipe(actor, state.ingredient)
            if opening then return Tin.open(actor, state, job, opening, needsOpener) end
        end
        local action = ISAddItemInRecipe:new(actor, state.recipe,
            state.baseItem, state.ingredient)
        local queued, reason, terminal = queueAction(actor, state, job, action, "combine")
        if queued then state.phase = "wait_combine" end
        return queued, reason, terminal
    end
    if state.phase == "wait_combine" then
        local done, reason, terminal = waitAction(state, "combine")
        if not done or not state.actionResult then return done, reason, terminal end
        state.resultItem = state.actionResult
        state.phase = state.spec.hot and "heat" or "deposit"
        job.target.cookPhase = state.spec.hot and "needs_heat" or "ready"
    end
    return CookPhases.tendHeat(actor, state, job, scan)
end

function CookPhases.tendHeat(actor, state, job, scan)
    if state.phase == "heat" then
        -- The engine cooks either the assembled pot or a raw sandwich filling.
        if heatFinished(state) then
            local finished, reason, terminal = finishHeat(state, job)
            if not finished then return false, reason, terminal end
        else
            local cooker = poweredCooker(scan, job)
            if not cooker then
                local handled, reason, terminal
                cooker, handled, reason, terminal = prepareOutdoor(actor, state, job, scan)
                if not cooker then return handled, reason, terminal end
            end
            local at, reason, terminal
            if cooker.kind then at, reason, terminal = approachOutdoor(actor, cooker, "chef_cook_meal")
            else at, reason, terminal = approach(actor, cooker.object, "chef_cook_meal") end
            if not at then return not terminal, reason, terminal end
            if cooker.kind == nil and select(1, call(cooker.object, "Activated")) ~= true then
                if not ISToggleStoveAction then return false, "chef_oven_action_missing", true end
                local actionName = state.heatPurpose == "ingredient"
                    and "prep_venison_oven_on" or "oven_on"
                local action, why = Heat.ownedToggle(actor, cooker.object, true, job, nil,
                    function(done, _, station)
                        if not done then return end
                        state.ownOven = cooker.object
                        job.target.ownOven, job.target.ownedOven = true, station
                        job.target.ownedOvenX, job.target.ownedOvenY, job.target.ownedOvenZ =
                            station.x, station.y, station.z
                    end, function() return ownsCook(actor, job) end)
                if not action then return false, why, true end
                local queued, queueReason, failed = queueAction(actor, state, job, action, actionName)
                if queued then state.phase = "wait_oven" end
                return queued, queueReason, failed
            end
            local reference
            if cooker.kind then
                if not Heat.working(cooker) then return false, "chef_fire_went_out", false end
                reference = Heat.identify(cooker)
                if not reference then return false, "chef_cooker_unidentified", true end
            end
            local moved, moveReason = U().transferItemVerified(U().inventory(actor),
                cooker.container, state.resultItem)
            if not moved then return false, moveReason, true end
            if reference then
                job.target.outdoorCooker = reference
                local owned = SC.BaseLife.active().chefOwnedHeat
                if owned and owned.objectId == reference.objectId then
                    owned.jobId, owned.deadline = job.id, nil
                    job.target.ownsOutdoorHeat = true
                end
            end
            state.cooker, state.phase = cooker, "wait_heat"
            job.target.cookPhase = state.heatPurpose == "ingredient"
                and "prep_venison_heating" or "heating"
            return true, "chef_meal_heating"
        end
    end
    if state.phase == "wait_oven" then
        local actionName = state.heatPurpose == "ingredient"
            and "prep_venison_oven_on" or "oven_on"
        local done, reason, terminal = waitAction(state, actionName)
        if done and state.actionResult then state.phase = "heat" end
        return done, reason, terminal
    end
    if state.phase == "wait_heat"
        and not contains(state.cooker.container, state.resultItem) then
        -- Someone took the food out of the cooker (usually the player
        -- helping themselves). Nothing is left to tend: switch off an oven
        -- this cook lit, then close the job. Reporting it as a failure left
        -- the job retrying the missing pot forever while the hot-cook guard
        -- refused every cancel, so the Chef could never leave duty or change
        -- role and the camp could not be abandoned.
        state.mealTaken, state.heatInterrupted, state.burnt = true, nil, nil
        job.target.mealTakenCleanup = true
        job.target.cookPhase = "meal_taken_cleanup"
        state.phase = "switch_off"
    end
    if state.phase == "wait_heat" then
        state.burnt = select(1, call(state.resultItem, "isBurnt")) == true
        local cooked = select(1, call(state.resultItem, "isCooked")) == true
        local heatStopped
        if state.cooker.kind then
            heatStopped = not Heat.working(state.cooker)
        else
            -- Power alone does not heat. The player, a stove timer or camp
            -- cleanup can switch the oven off while this cook waits.
            heatStopped = select(1, call(state.cooker.container, "isPowered")) ~= true
                or select(1, call(state.cooker.object, "Activated")) == false
        end
        if not state.burnt and not cooked and heatStopped then
            -- Take the unfinished food back out. Keeping it in an unpowered
            -- cooker makes both the job and its cancellation permanently wait.
            local at, reason, terminal
            if state.cooker.kind then
                at, reason, terminal = approachOutdoor(actor, state.cooker, "chef_recover_unheated_meal")
            else
                at, reason, terminal = approach(actor, state.cooker.object, "chef_recover_unheated_meal")
            end
            if not at then return not terminal, reason, terminal end
            local moved, moveReason = U().transferItemVerified(state.cooker.container,
                U().inventory(actor), state.resultItem)
            if not moved then return false, moveReason, true end
            job.target.cookPhase = state.heatPurpose == "ingredient"
                and "prep_venison_needs_heat" or "needs_heat"
            state.heatInterrupted = true
            state.phase = (state.ownOven or job.target.ownsOutdoorHeat) and "switch_off" or "heat"
            return true, "chef_heat_interrupted"
        end
        if not state.burnt and not cooked then return true, "chef_meal_heating" end
        local at, reason, terminal
        if state.cooker.kind then at, reason, terminal = approachOutdoor(actor, state.cooker, "chef_collect_meal")
        else at, reason, terminal = approach(actor, state.cooker.object, "chef_collect_meal") end
        if not at then return not terminal, reason, terminal end
        local moved, moveReason = U().transferItemVerified(state.cooker.container,
            U().inventory(actor), state.resultItem)
        if not moved then return false, moveReason, true end
        state.phase = "switch_off"
        job.target.cookPhase = state.heatPurpose == "ingredient"
            and "prep_venison_cooked"
            or (state.burnt and "burnt_recovery" or "ready")
    end
    if state.phase == "switch_off" then
        local settled, handled, outdoorReason, outdoorTerminal = switchOffOutdoor(actor, state, job)
        if not settled then return handled, outdoorReason, outdoorTerminal end
        if state.ownOven and select(1, call(state.ownOven, "Activated")) == true then
            local at, reason, terminal = approach(actor, state.ownOven, "chef_turn_off_oven")
            if not at then return not terminal, reason, terminal end
            local actionName = state.heatPurpose == "ingredient"
                and "prep_venison_oven_off" or "oven_off"
            local oven, exact = state.ownOven, job.target.ownedOven
            local action, issue
            if exact then
                action, issue = Heat.ownedToggle(actor, oven, false, job, exact, nil,
                    function() return ownsCook(actor, job) end)
            else
                action = ISToggleStoveAction:new(actor, oven)
                local complete = action.complete
                action.complete = function(self)
                    local result = complete(self)
                    if result == true then Heat.proveOvenOff(oven, job) end
                    return result
                end
            end
            if not action then return false, issue, true end
            local queued, queueReason, failed = queueAction(actor, state, job, action, actionName)
            if queued then state.phase = "wait_oven_off" end
            return queued, queueReason, failed
        end
        if state.ownOven then Heat.proveOvenOff(state.ownOven, job) end
        if state.mealTaken then
            job.target.cookPhase = "meal_taken"
            job.target.mealTakenCleanup = nil
            job.target.ownOven = nil
            states[actor] = nil
            return true, "chef_meal_taken", false, true
        end
        if state.heatInterrupted then
            state.heatInterrupted, state.ownOven, state.cooker = nil, nil, nil
            job.target.ownOven = nil
            state.phase = "heat"
            return true, "chef_heat_source_needed"
        end
        if state.burnt then return false, "chef_meal_burnt", true end
        local finished, reason, terminal = finishHeat(state, job)
        if not finished then return false, reason, terminal end
    end
    if state.phase == "wait_oven_off" then
        local actionName = state.heatPurpose == "ingredient"
            and "prep_venison_oven_off" or "oven_off"
        local done, reason, terminal = waitAction(state, actionName)
        if done and state.actionResult then
            if state.mealTaken then
                job.target.cookPhase = "meal_taken"
                job.target.mealTakenCleanup = nil
                job.target.ownOven = nil
                states[actor] = nil
                return true, "chef_meal_taken", false, true
            end
            if state.heatInterrupted then
                state.heatInterrupted, state.ownOven, state.cooker = nil, nil, nil
                job.target.ownOven = nil
                state.phase = "heat"
                return true, "chef_heat_source_needed"
            end
            if state.burnt then return false, "chef_meal_burnt", true end
            local finished, finishReason, failed = finishHeat(state, job)
            if not finished then return false, finishReason, failed end
        end
        return done, reason, terminal
    end
    return CookPhases.storeMeal(actor, state, job, scan)
end

function CookPhases.storeMeal(actor, state, job, scan)
    if state.phase == "portion" then
        local at, surface, terminal = approachCraftSurface(actor, scan)
        if not at then return not terminal, surface, terminal end
        state.craftSurface = surface
        if not contains(U().inventory(actor), state.resultItem)
            or not state.bowls or #state.bowls ~= 2
            or not contains(U().inventory(actor), state.bowls[1])
            or not contains(U().inventory(actor), state.bowls[2]) then
            return false, "chef_portion_inputs_missing", true
        end
        local queued, reason, terminal = queuePotPortions(actor, state, job)
        if queued then state.phase = "wait_portion" end
        return queued, reason, terminal
    end
    if state.phase == "wait_portion" then
        local done, reason, terminal = waitAction(state, "portion")
        if not done or not state.actionResult then return done, reason, terminal end
        state.portionIndex, state.resultItem = 1, state.portions[1]
        state.phase = "deposit"
        job.target.cookPhase = "portions_ready"
    end
    if state.phase == "return_pot" then
        local handled, reason, terminal, completed = returnPot(actor,
            state, job, scan)
        if completed then
            states[actor] = nil
            return true, "chef_meal_stored", false, true
        end
        return handled, reason, terminal
    end
    if state.phase == "deposit" then
        local handled, reason, terminal, completed = deposit(actor, state, job, scan)
        if completed then
            if state.portions and state.portionIndex
                < (state.portionCount or #state.portions) then
                state.portionIndex = state.portionIndex + 1
                state.resultItem = state.portions[state.portionIndex]
                job.target.portionIndex = state.portionIndex
                job.target.cookPhase = "portion_1_delivered"
                return true, reason
            end
            if state.portions then
                state.phase = "return_pot"
                job.target.cookPhase = "portions_delivered"
                return true, reason
            end
            states[actor] = nil
            return true, reason, false, true
        end
        return handled, reason, terminal
    end
    return true, "chef_working"
end

local function returnContainer(row)
    if not row or row.carried or not row.container then return nil end
    if row.storage then
        if SC.BaseLife.storage(row.storage.id) ~= row.storage
            or SC.BaseLife.resolveContainer(row.storage) ~= row.container then
            return nil
        end
    elseif select(1, call(row.object, "getContainer")) ~= row.container then
        return nil
    end
    return row.container
end

-- A completed return remains on the saved receipt. Recheck the exact token in
-- its original source on every retry, including after a save/load; a flag by
-- itself is not proof that the item is still there.
local function returnedSupply(actor, state, receipt)
    local origin = receipt.source
    if type(origin) ~= "table" or origin.carried then return nil end
    local source
    if origin.storageId ~= nil and SC.BaseLife.storage then
        local storage = SC.BaseLife.storage(origin.storageId)
        source = storage and SC.BaseLife.resolveContainer(storage) or nil
    else
        for _, row in ipairs(state.sources or {}) do
            local x, y, z = U().position(row.object)
            local index = select(1, call(row.object, "getObjectIndex"))
            if not row.carried and x == origin.x and y == origin.y
                and z == origin.z
                and (origin.index == nil or origin.index == index) then
                if source and source ~= row.container then return nil end
                source = row.container
            end
        end
    end
    if not source then return nil end
    local found
    for _, item in ipairs(U().inventoryItems(source, math.huge)) do
        local data = select(1, call(item, "getModData"))
        if type(data) == "table"
            and data.SC_ChefSupplyReceipt == receipt.token then
            if found then return nil end
            found = item
        end
    end
    return found
end

local function returnChefSupplies(actor, state)
    local inventory = U().inventory(actor)
    if not inventory then return false, "chef_inventory_missing" end
    local borrowed = {}
    for _, entry in ipairs(state.borrowed or {}) do
        borrowed[entry.item] = entry.source
    end
    local receiptsByToken = {}
    for _, receipt in ipairs(state.job and state.job.target
        and state.job.target.chefSupplies or {}) do
        receiptsByToken[receipt.token] = receipt
    end
    local artifacts, seen = {}, {}
    local jobId = state.jobId
    local personalSupplies = {}
    for _, receipt in ipairs(state.job and state.job.target
        and state.job.target.chefSupplies or {}) do
        if receipt.source and receipt.source.carried then
            personalSupplies[receipt.token] = true
        end
    end
    local function personalOutput(item)
        local data = select(1, call(item, "getModData"))
        if type(data) ~= "table" then return false end
        if data.SC_ChefPotJobId == jobId then
            return state.baseRow and state.baseRow.carried == true
        end
        if data.SC_ChefPrepJobId ~= jobId then return false end
        local row = data.SC_ChefPrepKind == "bread" and state.prepBreadRow
            or data.SC_ChefPrepKind == "fish" and state.prepFishRow
            or data.SC_ChefPrepKind == "venison" and state.rawVenisonRow
            or data.SC_ChefPrepKind == "pasta" and state.baseRow
        return row and row.carried == true
    end
    local function add(item)
        local data = item and select(1, call(item, "getModData"))
        local token = type(data) == "table" and data.SC_ChefSupplyReceipt
        if item and contains(inventory, item) and not seen[item]
            and not (state.unresolvedSupplies and state.unresolvedSupplies[item])
            and not personalSupplies[token]
            and not personalOutput(item) then
            seen[item] = true
            artifacts[#artifacts + 1] = item
        end
    end
    for _, entry in ipairs(state.borrowed or {}) do add(entry.item) end
    for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
        local data = select(1, call(item, "getModData"))
        if type(data) == "table" and (data.SC_ChefJobId == jobId
            or data.SC_ChefPrepJobId == jobId
            or data.SC_ChefPotJobId == jobId) then add(item) end
    end
    add(state.resultItem)
    add(state.emptyPot)
    for _, item in ipairs(state.portions or {}) do add(item) end
    local fridge
    if state.scan then fridge = storageDestinations(state.scan, state.resultItem)[1] end
    for _, item in ipairs(artifacts) do
        local destination = returnContainer(borrowed[item])
        if borrowed[item] and not destination then
            return false, "chef_return_source_missing"
        end
        if not destination then
            local data = select(1, call(item, "getModData"))
            if type(data) == "table" and data.SC_ChefPotJobId == jobId then
                destination = returnContainer(state.baseRow)
            elseif Chef.isPrepared(item) and fridge then
                destination = fridge.container
            end
            destination = destination or returnContainer(state.baseRow)
                or returnContainer(state.prepBreadRow)
                or returnContainer(state.prepFishRow)
                or returnContainer(state.ingredientRow)
        end
        if not destination then return false, "chef_return_storage_missing" end
        local moved, moveReason = U().transferItemVerified(inventory,
            destination, item)
        if moved ~= true or not contains(destination, item) then
            return false, moveReason or "chef_supply_return_failed"
        end
        local data = select(1, call(item, "getModData"))
        local receipt = type(data) == "table"
            and receiptsByToken[data.SC_ChefSupplyReceipt] or nil
        if receipt and borrowed[item] then receipt.returned = true end
    end
    for item in pairs(state.unresolvedSupplies or {}) do
        if contains(inventory, item) then
            local data = select(1, call(item, "getModData"))
            if type(data) == "table" then data.SC_ChefSupplyReceipt = nil end
        end
    end
    return true
end

-- Supply receipts only matter while a job runs: they rebind exact items after
-- a reload. Once the job ends, strip its tokens from everything it touched so
-- the tag does not ride along in storage and saves.
local function releaseSupplyTokens(actor, state, job)
    local target = job and job.target or state and state.job and state.job.target
    local receipts = type(target) == "table" and target.chefSupplies or nil
    if type(receipts) ~= "table" then return end
    local tokens = {}
    for _, receipt in ipairs(receipts) do
        if type(receipt) == "table" and receipt.token ~= nil then
            tokens[receipt.token] = true
        end
    end
    local function clear(item)
        local data = item and select(1, call(item, "getModData"))
        if type(data) == "table" and data.SC_ChefSupplyReceipt ~= nil
            and tokens[data.SC_ChefSupplyReceipt] then
            data.SC_ChefSupplyReceipt = nil
        end
    end
    for _, item in ipairs(U().inventoryItems(U().inventory(actor), math.huge)) do
        clear(item)
    end
    if state then
        for _, entry in ipairs(state.borrowed or {}) do clear(entry.item) end
        clear(state.resultItem)
        clear(state.emptyPot)
        for _, item in ipairs(state.portions or {}) do clear(item) end
        for _, receipt in ipairs(receipts) do
            if type(receipt) == "table" and receipt.returned == true then
                clear(returnedSupply(actor, state, receipt))
            end
        end
    end
end

function Chef.prepareActorRetirement(actor)
    local base = SC.BaseLife and SC.BaseLife.active()
    local id = U().idOf(actor)
    if not id then return end
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "cook" and (job.assignedId or job.reservedBy) == id then
            local state = states[actor]
            local heater = base.chefOwnedHeat
            if heater and heater.jobId == job.id then heater.retired = true end
            releaseSupplyTokens(actor, state and state.jobId == job.id and state or nil, job)
        end
    end
end

function Chef.forgetGoneJob(job)
    local camp = SC.BaseLife.active()
    local heater = camp and camp.chefOwnedHeat
    if heater and heater.jobId == job.id then heater.retired = true end
    for actor, state in pairs(states) do
        if state.jobId == job.id then
            releaseSupplyTokens(actor, state, job)
            states[actor] = nil
        end
    end
    -- A borrowed item outside the loaded inventory loses its exact marker
    -- on next observation through BaseLife.chefSupplyReserved.
    if job.target then job.target.chefSupplies = nil end
end

-- The meal is served, so a missing or full shelf must not keep the cook here.
local function returnOpener(actor, job, receipt, item)
    local transfer = stateFor(actor, job).transfer
    local storage, source, reason = SC.BaseWork.loanShelf(actor, item, receipt.source.storageId)
    local allowed = storage ~= nil
    if storage and storage.category ~= "tools" then
        allowed, reason = SC.BaseLife.storageAcceptsDeposit(storage, source)
    end
    if allowed == true then
        local handled, why, destination = SC.BaseWork.returnToStorage(actor, transfer, storage, source, item)
        if handled and why ~= "base_supply_returned" then return false, why end
        if handled then
            receipt.source.storageId, receipt.returned = destination.id, true
            return true
        end
        reason = why
    end
    local released, why = SC.BaseWork.cancelHabitWithdrawal(actor, transfer, reason)
    if released ~= true then return false, why end
    SC.Needs.oweTinTool(actor, item, receipt.source.storageId)
    receipt.returned = true
    return true
end

local function returnHeatSupplies(actor, job)
    local inventory = U().inventory(actor)
    for _, receipt in ipairs(job.target and job.target.chefSupplies or {}) do
        if (receipt.heatSupply == true or receipt.tinSupply == "opener") and not receipt.returned and receipt.source and receipt.source.storageId then
            local item = findInventoryItem(inventory, function(candidate)
                local data = U().modData(candidate)
                return data and data.SC_ChefSupplyReceipt == receipt.token
            end)
            if item then
                local storage = SC.BaseLife.storage(receipt.source.storageId)
                if receipt.tinSupply == "opener" then
                    local returned, reason = returnOpener(actor, job, receipt, item)
                    if not returned then return false, reason end
                elseif storage then
                    local source, object = SC.BaseLife.resolveContainer(storage), SC.BaseLife.resolveObject(storage)
                    if not source or not object then return false, "chef_fire_supply_home_unloaded" end
                    local at, reason, terminal = approach(actor, object, "chef_return_fire_supply")
                    if not at then
                        if not terminal then return false, reason end
                    else
                        local moved, why = U().transferItemVerified(inventory, source, item)
                        if not moved or not contains(source, item) then return false, why or "chef_fire_supply_return_failed" end
                        receipt.returned = true
                    end
                end
            end
        end
    end
    return true
end

function Chef.update(actor, baseState, job, player)
    local before = states[actor]
    local handled, reason, terminal, completed
    if before and before.jobId == job.id and before.finishedCooking then
        handled, reason, completed = true, before.finishedCooking, true
    else
        handled, reason, terminal, completed = updateCook(actor, baseState, job, player)
    end
    if completed == true then
        local state = states[actor] or before
        local returned, returnReason = returnHeatSupplies(actor, job)
        if not returned then
            state = state or stateFor(actor, job)
            state.finishedCooking = reason
            states[actor] = state
            return true, returnReason
        end
        releaseSupplyTokens(actor, state and state.jobId == job.id and state or nil, job)
        if state and state.finishedCooking then states[actor] = nil end
    end
    return handled, reason, terminal, completed
end

function Chef.mustTendHeat(actor, job)
    if not job or job.type ~= "cook" then return false end
    local state = states[actor]
    local target = job.target
    if target and (target.ownsOutdoorHeat or target.outdoorCleanup or target.ovenCleanup) then return true end
    if state and state.jobId == job.id then
        return state.phase == "wait_heat" and state.cooker ~= nil
            and contains(state.cooker.container, state.resultItem)
    end
    -- After a reload, receipt reconstruction must run before night shelter
    -- routing can move the cook away from a loaded hot vessel.
    local phase = job.target and job.target.cookPhase
    return phase == "heating" or phase == "prep_venison_heating"
end

function Chef.canCancelActor(actor, reason)
    local state = states[actor]
    if not state then return true end
    if state.action and state.actionResult == nil and state.actionFailed == nil then
        -- The native queue does not expose a safe action-specific cancellation
        -- for every Build 42 action. Leave its job owned until outcome known.
        return false, "chef_native_action_pending"
    end
    if state.phase == "wait_heat" or state.fireOperation or ownedOutdoorHeat(state.job) or (state.ownOven
        and select(1, call(state.ownOven, "Activated")) == true) then
        return false, "chef_hot_cook_in_progress"
    end
    if state.nativeCommitted and state.actionFailed
        and state.actionResult == nil then
        return false, "chef_native_outcome_unknown"
    end
    if state.nativeCommitted and reason ~= "chef_job_cancelled" then
        return false, "chef_job_cancel_required"
    end
    if state.recovered then
        local phase = state.job and state.job.target
            and state.job.target.cookPhase or nil
        if phase == "supplies_withdrawn"
            and state.recoveryIssue == "chef_restart_needs_recovery" then
            -- This phase precedes every native cooking action. Cancellation
            -- is safe only when every exact withdrawal receipt is still on
            -- the cook and its source was rebound without ambiguity.
            local receipts = state.job.target.chefSupplies or {}
            local wanted, found = {}, {}
            if #receipts == 0 then
                return false, "chef_return_receipt_recovery_required" end
            for _, receipt in ipairs(receipts) do
                if receipt.token == nil or wanted[receipt.token] then
                    return false, "chef_return_receipt_recovery_required" end
                wanted[receipt.token] = receipt
            end
            for _ in pairs(state.unresolvedSupplies or {}) do
                return false, "chef_return_receipt_recovery_required"
            end
            for _, item in ipairs(U().inventoryItems(U().inventory(actor), math.huge)) do
                local data = select(1, call(item, "getModData"))
                local token = type(data) == "table" and data.SC_ChefSupplyReceipt
                if wanted[token] then
                    if found[token] then
                        return false, "chef_return_receipt_recovery_required" end
                    found[token] = true
                end
            end
            for token, receipt in pairs(wanted) do
                if receipt.returned == true then
                    if found[token] or not returnedSupply(actor, state, receipt) then
                        return false, "chef_return_receipt_recovery_required" end
                elseif not found[token] then
                    return false, "chef_return_receipt_recovery_required" end
            end
            return true
        end
        local early = phase == "supplies_withdrawn"
            or phase == "base_carried" or phase == "dry_carried"
            or phase == "ingredients_carried" or phase == "bowl_1_carried"
            or phase == "bowl_2_carried" or phase == "bowls_carried"
            or phase == "fill_pot_queued" or phase == "fill_pot_done"
        local missingInput = state.recoveryIssue == "chef_receipt_base_missing"
            or state.recoveryIssue == "chef_dry_receipt_missing"
            or state.recoveryIssue == "chef_receipt_ingredient_missing"
            or state.recoveryIssue == "chef_supply_receipt_conflict"
            or state.recoveryIssue == "chef_supply_source_ambiguous"
        -- The missing input is absent from the restored inventory. Exact
        -- marked supplies still present can be returned; no native action is
        -- pending in these phases, so cancellation need not deadlock the cook.
        if not early or not missingInput then
            return false, "chef_return_receipt_recovery_required" end
    end
    return true
end

function Chef.cancelActor(actor, reason)
    local allowed, blockReason = Chef.canCancelActor(actor, reason)
    if allowed ~= true then return false, blockReason end
    local state = states[actor]
    if not state then return true end
    if state.tinOpening then
        local stopped, reason = Tin.settle(state, true)
        if not stopped then return false, reason end
    end
    local returned, returnReason = returnChefSupplies(actor, state)
    if returned ~= true then return false, returnReason end
    releaseSupplyTokens(actor, state, state.job)
    if reason ~= "chef_job_cancelled" and state.job then
        local manual = state.job.target and state.job.target.manual
        state.job.target = { manual = manual == true }
    end
    states[actor] = nil
    return true
end

function Chef.canCancelJob(job, ownerId)
    if not job or job.type ~= "cook" then return false, "not_cook_job" end
    if job.target and (job.target.cookPhase == "heating"
        or job.target.cookPhase == "prep_venison_heating") then
        return false, "chef_hot_cook_recovery_pending"
    end
    local actorId = ownerId or job.assignedId
    local actor = actorId and U().resolveActor(actorId) or nil
    local state = actor and states[actor] or nil
    if state and state.jobId == job.id then
        return Chef.canCancelActor(actor, "chef_job_cancelled")
    end
    if job.target and job.target.ovenCleanup then return true end
    if job.target and job.target.cookPhase ~= nil
        and job.target.cookPhase ~= "selected" then
        return false, "chef_return_receipt_recovery_required"
    end
    return true
end

function Chef.cancelJob(job, ownerId)
    local allowed, blockReason = Chef.canCancelJob(job, ownerId)
    if allowed ~= true then return false, blockReason end
    local actorId = ownerId or job.assignedId
    local actor = actorId and U().resolveActor(actorId) or nil
    local state = actor and states[actor] or nil
    if state and state.jobId == job.id then
        return Chef.cancelActor(actor, "chef_job_cancelled")
    end
    return true
end

-- This saved phase precedes the first recipe action. In an abandoned
-- camp the exact known inputs can stay with the cook, without a return trip.
function Chef.abandonWithdrawnSupplies(job, ownerId)
    local target = job.target
    if not target or target.cookPhase ~= "supplies_withdrawn" then
        return false, "chef_return_receipt_recovery_required"
    end
    local actor, why = SC.BaseWork.abandonWorker(ownerId)
    if not actor then return false, why end
    local state = states[actor]
    if ownedOutdoorHeat(job)
        or state and (state.jobId ~= job.id or state.action or state.nativeCommitted
            or state.fireOperation or state.ownOven) then
        return false, "base_abandon_worker_busy"
    end
    local personal = SC.PersonalItems
    if not personal or not personal.walkActorInventory then return false end
    local wanted, found, conflict = {}, {}, false
    local receipts = target.chefSupplies
    if type(receipts) ~= "table" or #receipts == 0 then return false end
    for _, receipt in ipairs(receipts) do
        if type(receipt) ~= "table" or type(receipt.token) ~= "string" or wanted[receipt.token] or receipt.returned then
            return false, "chef_return_receipt_recovery_required"
        end
        wanted[receipt.token] = true
    end
    local _, complete = personal.walkActorInventory(actor, function(item)
        local data = U().modData(item)
        local token = data and data.SC_ChefSupplyReceipt
        if not wanted[token] then return end
        if found[token] or personal.ownedBy(item, actor) ~= true then conflict = true return false end
        found[token] = data
    end, { budget = 4096 })
    if not complete or conflict then return false, "chef_return_receipt_recovery_required" end
    for token in pairs(wanted) do
        if not found[token] then return false, "chef_return_receipt_recovery_required" end
    end
    for _, data in pairs(found) do data.SC_ChefSupplyReceipt = nil end
    states[actor] = nil
    return true
end

function Chef.canLeaveDuty(actorId)
    if SC.Preserve then
        local allowed, reason = SC.Preserve.canLeaveDuty(actorId)
        if allowed ~= true then return false, reason end
    end
    local base = SC.BaseLife and SC.BaseLife.active()
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "cook" and job.assignedId == actorId then
            local allowed, reason = Chef.canCancelJob(job, job.reservedBy)
            if allowed ~= true then return false, reason end
        end
    end
    return true
end

function Chef.reconcileExpiredJob(job)
    if job and job.type == "cook" then
        if SC.BaseLife.releaseGoneWorkerJob(job) then return true, "expired_job_worker_gone" end
        return false, "chef_receipt_recovery_required"
    end
    return true
end

function Chef.reset(actor)
    if actor then states[actor], autoChecks[actor] = nil, nil
    else
        states = setmetatable({}, { __mode = "k" })
        scans = setmetatable({}, { __mode = "k" })
        autoChecks = setmetatable({}, { __mode = "k" })
    end
end

SC.Lifecycle.on("actor-retired-items", "chef", function(actor)
    local owner = SC.ChefWork
    if owner and owner.prepareActorRetirement then return owner.prepareActorRetirement(actor) end
end, { order = 20 })

if not Custody.registered("chef-supply", "SCChefWork") then
    Custody.claim {
        name = "chef-supply", owner = "SCChefWork", marks = { "SC_ChefSupplyReceipt" },
        check = Checks.chefSupply,
        jobId = function(_, data, mark)
            local token = data[mark]
            return type(token) == "string" and token:match("^(.*):%d+$") or nil
        end,
    }
end

if SC.CampJobs and SC.CampJobs.registerRolePlanner then
    SC.CampJobs.registerRolePlanner {
        name = "chef", role = "chef", rank = 10, owner = "ChefWork",
        method = "ensureAutomaticJob", methodCheck = "function",
    }
end

return Chef
