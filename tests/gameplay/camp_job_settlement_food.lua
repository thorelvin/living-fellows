-- SPDX-License-Identifier: MIT
-- Cold settlement receipts for the kitchen. Only world objects are simulated.
local F = CampJobSettlement
local SC = LivingFellows
local Life, Chef = SC.BaseLife, SC.ChefWork
local preserveMark = "SC_PreservationJob"

local function ovenAt(ctx, active)
    local oven, container = ctx.object("Stove", "stove")
    oven.__class = "IsoStove"
    oven.active = active
    function oven:isMicrowave() return false end
    function oven:Activated() return self.active end
    function container:isPowered() return true end
    return oven, container
end

local function herbRack(ctx)
    local rack, container = ctx.object("Base.Herb_Drying_Rack", "rack")
    local component = { DryingCraftLogic = {} }
    local startMode = { Manual = {} }
    local script = { getName = function() return "Base.Herb_Drying_Rack" end }
    local logic = { getStartMode = function() return startMode.Manual end }
    ctx.override(_G, "ComponentType", component)
    ctx.override(_G, "StartMode", startMode)
    function rack:getEntityScript() return script end
    function rack:getComponent(kind)
        if kind == component.DryingCraftLogic then return logic end
    end
    assert(SC.Preserve.markRack(rack), "could not mark the settlement drying rack")
    return rack, container
end

local function stableId(item)
    return (assert(SC.GameplayUtil.itemStableId(item, true), "fixture item lacks a stable ID"))
end

local function probeWriter(item, mark)
    if mark ~= preserveMark then return nil end
    local writer = assert(SC_TEST_CAPTURED_LOCALS.SCPreserve.tag)
    local data = item:getModData()
    local saved = data[mark]
    local accepted = writer(item, { id = "job:9999" }) ~= nil
    data[mark] = saved
    return accepted
end

local function preservationStorage(ctx)
    local supplies = ctx.storage("preservation_supplies")
    ctx.storage("preserved_reserve")
    ctx.storage("food")
    ctx.markProbe = probeWriter
    return supplies, assert(Life.resolveContainer(supplies))
end

local function herbReceipt(ctx, phase, location)
    local rack, rackBin = herbRack(ctx)
    local supplies, shelf = preservationStorage(ctx)
    local destination = location == "worker" and ctx.inventory(ctx.worker)
        or location == "rack" and rackBin or shelf
    local hasOutput = phase == "ready" or phase == "deliver"
    local inputMark = location ~= "shelf" and not hasOutput and { [preserveMark] = ctx.job.id } or {}
    local input = ctx.item("Base.Basil", inputMark, not hasOutput and destination or nil)
    local receipt = {
        method = "rack", phase = phase, station = assert(Life.describeObject(rack, false)),
        recipe = "DryBasil", produceType = "Base.Basil", outputType = "Base.BasilDried",
        entries = { { id = stableId(input), storageId = supplies.id, group = 1 } },
        nextCheck = 0,
    }
    if hasOutput then
        local output = ctx.item(receipt.outputType, { [preserveMark] = ctx.job.id }, destination)
        receipt.outputs = { stableId(output) }
        if phase == "ready" and location == "worker" then
            local consumed = ctx.item("Base.Basil", {})
            local remaining = ctx.item(receipt.outputType, { [preserveMark] = ctx.job.id }, rackBin)
            receipt.entries[2] = { id = stableId(consumed), storageId = supplies.id, group = 1 }
            receipt.outputs[2] = stableId(remaining)
        end
    end
    ctx.job.target = receipt
    return input
end

local function rackCase(name, phase, location, options)
    options.role, options.fixture = "chef", true
    F.case("preserve", name, options, function(ctx)
        herbReceipt(ctx, phase, location)
        if name == "drying-not-due" then ctx.job.target.nextCheck = 1000000 end
        if phase == "review" then ctx.job.target.disturbed = true end
    end)
end

rackCase("gather-unassigned", "gather", "shelf", {})
rackCase("gather-assigned", "gather", "worker", { assigned = true, leased = true })
rackCase("load-carried", "load", "worker", { assigned = true, leased = true })
rackCase("starting-rack", "starting", "rack", { assigned = true, leased = true })
rackCase("drying-unassigned", "drying", "rack", {})
rackCase("drying-leased", "drying", "rack", { leased = true })
rackCase("drying-not-due", "drying", "rack", {})
rackCase("ready-rack", "ready", "rack", { leased = true })
rackCase("ready-partly-collected", "ready", "worker", { assigned = true, leased = true })
rackCase("deliver-carried", "deliver", "worker", { assigned = true, leased = true })
rackCase("deliver-pantry-full", "deliver", "worker", { assigned = true, blocked = "preserve_pantry_full" })
rackCase("review-player", "review", "worker", { assigned = true, blocked = "preserve_needs_review" })

local function markerCase(name, holder)
    F.case("preserve", name, { role = "chef", markOnly = true, fixture = true }, function(ctx)
        local herb = herbReceipt(ctx, "gather", "shelf")
        herb:getModData()[preserveMark] = holder or ctx.job.id
        ctx.markHolder(herb, preserveMark)
    end)
end
markerCase("mark-different-live-batch")
markerCase("mark-gone-batch", "job:9998")

-- Roe is a supported one-item MakeJar produce group. Keep the input identities
-- after crafting, including the exact knife the Chef still has to return.
local jarInputs = {
    "Base.KitchenKnife", "Base.EmptyJar", "Base.JarLid", "Base.FishRoe",
    "Base.Vinegar", "Base.Salt", "Base.WaterBottle",
}
local function jarReceipt(ctx, phase, owned, active)
    local oven, ovenBin = ovenAt(ctx, active)
    local supplies = preservationStorage(ctx)
    local carried = ctx.inventory(ctx.worker)
    local entries = {}
    for group, kind in ipairs(jarInputs) do
        local present = phase == "jarring" or group == 1
        local item = ctx.item(kind, present and { [preserveMark] = ctx.job.id } or {}, present and carried or nil)
        entries[group] = { id = stableId(item), storageId = supplies.id, group = group }
    end
    local receipt = {
        method = "jar", phase = phase, station = assert(Life.describeObject(oven, true)),
        recipe = "MakeJar", produceType = "Base.FishRoe", outputType = "Base.CannedRoe",
        entries = entries, verifiedOven = true, ovenOwned = owned,
    }
    if phase ~= "jarring" then
        local jar = ctx.item(receipt.outputType, { [preserveMark] = ctx.job.id },
            (phase == "heat_load" or phase == "deliver") and carried or ovenBin)
        if phase == "deliver" then function jar:isCooked() return true end end
        receipt.outputs = { stableId(jar) }
    end
    ctx.job.target = receipt
    ctx.heat = function() return owned and oven:Activated() end
    ctx.heatRecovery = function()
        local record = SC.ChefHeat.ownedOven(Life.active(), receipt.station.objectId)
        return record and record.jobId == ctx.id and SC.ChefHeat.ovenOrphaned(Life.active(), record)
    end
    return oven
end

local function jarCase(name, phase, owned, active, options, after)
    options.role, options.fixture = "chef", true
    F.case("preserve", name, options, function(ctx)
        local oven = jarReceipt(ctx, phase, owned, active)
        if after then after(ctx, oven) end
    end)
end

jarCase("jarring-carried", "jarring", false, false, { assigned = true, leased = true })
jarCase("jarring-queued", "jarring", false, false, { assigned = true, leased = true },
    function(ctx) ctx.job.target.craftQueued = true end)
jarCase("heat-load-carried", "heat_load", false, false, { assigned = true, leased = true })
jarCase("heating-preexisting-oven", "heating", false, true, { assigned = true, leased = true })
jarCase("heating-owned-hot", "heating", true, true, { assigned = true, leased = true, soleWorker = true })
jarCase("heating-owned-replacement-chef", "heating", true, true, { assigned = true, leased = true })
jarCase("heating-owned-switched-off", "heating", true, false, { assigned = true, leased = true })
jarCase("heating-owned-unloaded-oven", "heating", true, true,
    { assigned = true, blocked = "preserve_oven_unloaded", soleWorker = true },
    function(ctx)
        local station = ctx.job.target.station
        ctx.afterRestore = function()
            local grid = SC.GameplayUtil.gridSquare
            ctx.override(SC.GameplayUtil, "gridSquare", function(x, y, z)
                if x == station.x and y == station.y and z == station.z then return nil end
                return grid(x, y, z)
            end)
        end
    end)
jarCase("deliver-sealed-reserve-full", "deliver", false, false,
    { assigned = true, blocked = "preserve_reserve_full" })

local function cookCase(name, options, setup)
    options.role, options.fixture = "chef", true
    F.case("cook", name, options, setup)
end

cookCase("before-withdrawal", { assigned = true, leased = true }, function(ctx)
    ctx.job.target = { recipe = "Salad", cookPhase = "selected", manual = true }
end)

local function cookingSupply(ctx)
    local food = ctx.storage("food")
    local token = ctx.job.id .. ":1"
    local bowl = ctx.item("Base.Bowl", { SC_ChefSupplyReceipt = token }, ctx.inventory(ctx.worker))
    ctx.job.target = {
        recipe = "Salad", cookPhase = "supplies_withdrawn", manual = true,
        chefSupplySerial = 1, chefSupplies = {
            { token = token, oldId = bowl:getID(), source = { storageId = food.id } },
        },
    }
    ctx.markHolder(bowl, "SC_ChefSupplyReceipt", function(value)
        return Life.chefSupplyReserved({ SC_ChefSupplyReceipt = value })
    end)
    ctx.markProbe = function(item, mark, value)
        if mark ~= "SC_ChefSupplyReceipt" then return nil end
        local captures = SC_TEST_CAPTURED_LOCALS.SCChefWork
        local writer = captures and captures.recordSupply
        if not writer then return nil end
        local accepted = writer({ job = { id = "job:9999", target = {} } }, { carried = true }, item)
        item:getModData()[mark] = value
        return accepted
    end
end

local function recipe(name)
    return { getUntranslatedName = function() return name end }
end

local function restoreCook(ctx, name, expected)
    ctx.override(_G, "getEvolvedRecipes", function() return { recipe(name) } end)
    local actor = ctx.actors[ctx.worker]
    for _ = 1, 256 do
        local handled, reason = Chef.update(actor, nil, ctx.job)
        if reason ~= "chef_scan_pending" then
            assert(reason == expected, "unexpected cold Chef receipt: " .. tostring(handled) .. "/" .. tostring(reason))
            return
        end
    end
    error("cold Chef receipt did not finish scanning the camp")
end

cookCase("ingredients-carried-cold", { assigned = true, leased = true }, cookingSupply)
cookCase("ingredients-carried-rebound", { assigned = true, leased = true }, function(ctx)
    cookingSupply(ctx)
    ctx.afterRestore = function()
        -- The native recipe has not started. The real owner rebinds the exact
        -- stock receipt before settling this earliest recovered phase.
        restoreCook(ctx, "Salad", "chef_restart_needs_recovery")
    end
end)
cookCase("ingredients-carried-work-blocked", {
    assigned = true, blocked = "chef_food_storage_unavailable",
}, cookingSupply)

local function hotMeal(ctx, owned, outline)
    local oven, container, cooker
    if outline == "outdoor" then
        oven, container = ctx.object("Barbecue", "barbecue")
        oven.__class, oven.active = "IsoBarbecue", true
        function oven:isLit() return self.active end
        function oven:getFuelAmount() return 45 end
        cooker = assert(SC.ChefHeat.identify(assert(SC.ChefHeat.onSquare(oven:getSquare(), oven))))
        cooker.jobId, cooker.deadline = ctx.job.id, SC_TEST_CLOCK + 100000
        ctx.base.chefOwnedHeat = cooker
    else
        oven, container = ovenAt(ctx, true)
    end
    local meal = ctx.item("Base.PotOfSoupRecipe", {}, container)
    meal:getModData().SC_ChefJobId = ctx.job.id
    local square = oven:getSquare()
    ctx.job.target = {
        recipe = "Soup", cookPhase = "heating", manual = true,
        ownOven = owned and not cooker or nil,
        ownedOvenX = owned and not cooker and square:getX() or nil,
        ownedOvenY = owned and not cooker and square:getY() or nil,
        ownedOvenZ = owned and not cooker and square:getZ() or nil,
        ownsOutdoorHeat = cooker and true or nil, outdoorCooker = cooker,
    }
    ctx.heat = function() return owned and oven.active end
    ctx.heatRecovery = function()
        local station = Life.describeObject(oven, false)
        local record = station and SC.ChefHeat.ownedOven(Life.active(), station.objectId)
        return record and record.jobId == ctx.id and SC.ChefHeat.ovenOrphaned(Life.active(), record)
    end
end

cookCase("heating-owned-oven", { assigned = true, leased = true, soleWorker = true }, function(ctx)
    hotMeal(ctx, true)
    ctx.afterRestore = function() restoreCook(ctx, "Soup", "chef_meal_heating") end
end)
cookCase("heating-preexisting-oven", { assigned = true, leased = true, soleWorker = true }, function(ctx)
    hotMeal(ctx, false)
end)
cookCase("heating-owned-outdoor", { assigned = true, leased = true, soleWorker = true }, function(ctx)
    hotMeal(ctx, true, "outdoor")
    ctx.heatRecovery = function()
        return SC.ChefWork.ensureFireCleanup(ctx.actors.generalist, Life.resident("generalist"))
    end
end)
