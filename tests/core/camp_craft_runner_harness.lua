-- SPDX-License-Identifier: MIT
-- The camp craft runner end to end: plan from camp demand, borrow exact
-- shelf inputs, walk to a real worktop, run the stock craft, put the output
-- and borrowed tools away, and leave a guard's spear with the guard.
local SC = LivingFellows
local checks = 0
local function check(value, why)
    checks = checks + 1
    assert(value, "camp craft runner " .. checks .. ": " .. why)
end

local cells = {}
local function square(x, y)
    local key = x .. ":" .. y
    cells[key] = cells[key] or { x = x, y = y, z = 0, canReachTo = function() return true end }
    return cells[key]
end
local here, bench, far = square(25, 25), square(27, 25), square(40, 25)
local base = { id = "base:1", core = here }
local now, status, pacing, jobs, started, said, walks = 100000, nil, false, {}, {}, {}, {}
local nextJob = 0

local function newActor(id, at)
    local actor = { id = id, items = {}, square = at }
    function actor:getParent() return self end
    function actor:canUseAsGenericCraftingSurface() return true end
    return actor
end
local medic, guard = newActor("medic", here), newActor("guard", here)
local residents = { medic = { role = "medic", duty = true }, guard = { role = "guard", duty = true } }

local function item(kind)
    return { kind = kind, data = {}, getContainer = function(self) return self.container end }
end
local function put(container, value)
    container.items[#container.items + 1], value.container = value, container
    return value
end
local function contains(container, target)
    for _, value in ipairs(container.items) do if value == target then return true end end
    return false
end
local function move(source, destination, target)
    for index, value in ipairs(source.items) do
        if value == target then
            table.remove(source.items, index)
            return put(destination, value)
        end
    end
end
local function count(container, kind)
    local total = 0
    for _, value in ipairs(container.items) do if value.kind == kind then total = total + 1 end end
    return total
end

local rows, byId = {}, {}
local function shelf(category)
    local row = { id = "storage:" .. (#rows + 1), category = category, items = {} }
    rows[#rows + 1], byId[row.id] = row, row
    return row
end
local medical, tools, general = shelf("medical"), shelf("tools"), shelf("general")
local mortar = put(tools, item("Base.MortarPestle"))
local herbs = {}
for index = 1, 5 do herbs[index] = put(medical, item("Base.Plantain")) end
local knife = put(tools, item("Base.KitchenKnife"))
local stick = put(general, item("Base.LongStick"))

local surface = { square = bench }
function surface:isGenericCraftingSurface() return true end

local function position(value)
    local at = value and (value.square or value)
    if at then return at.x, at.y, at.z end
end
SC.GameplayUtil = {
    call = function(object, method, ...)
        if not object or type(object[method]) ~= "function" then return nil, false end
        return object[method](object, ...), true
    end,
    nowMs = function() return now end,
    gridSquare = function(x, y) return cells[x .. ":" .. y] end,
    squareOf = function(value) return value and (value.square or value) end,
    position = position,
    distance = function(a, b)
        local ax, ay = position(a)
        local bx, by = position(b)
        return math.sqrt((ax - bx)^2 + (ay - by)^2)
    end,
    inventory = function(value) return value end,
    inventoryItems = function(value) return value.items end,
    inventoryItemsDeep = function(value)
        local result = {}
        for _, entry in ipairs(value.items) do result[#result + 1] = entry end
        return result
    end,
    listSize = function(list) return #(list or {}) end,
    each = function(list, limit, visit, offset)
        for index = offset + 1, math.min(offset + limit, #(list or {})) do visit(list[index]) end
    end,
    inventoryContains = contains,
    modData = function(value) return value.data end,
    itemType = function(value) return value.kind end,
    containerHasRoom = function() return true end,
    idOf = function(value) return value and value.id end,
    directInteractionAccess = function() return nil, { here } end,
    squareObjects = function() end,
}
SC.BaseLife = {
    active = function() return base end,
    resident = function(id) return residents[id] end,
    trapJobFor = function() return nil end,
    trapSupplyJob = function() return nil end,
    campCraftJob = function(actorId, recipeId)
        for _, job in pairs(jobs) do
            if not job.done and (actorId and job.assignedId == actorId or recipeId and job.recipeId == recipeId) then
                return job
            end
        end
    end,
    outdoorNightRestricted = function() return false end,
    isOutdoorSquare = function() return false end,
    isInside = function(point) return point.x < 100 end,
    restriction = function() return nil end,
    trapSites = function() return {} end,
    storage = function(id) return byId[id] end,
    resolveContainer = function(row) return row end,
    withdrawable = function() return true end,
    storageRows = function(category)
        local result = {}
        for _, row in ipairs(rows) do
            if not category or row.category == category then result[#result + 1] = row end
        end
        return result
    end,
    depositStorageRows = function(category) return SC.BaseLife.storageRows(category) end,
    storageAcceptsDeposit = function(row) return not row.full end,
    storageReserve = function() return 0 end,
    availableCountExact = function(row, kind) return count(row, kind) end,
    enqueueJob = function(spec)
        nextJob = nextJob + 1
        spec.id, spec.reservedBy = "job:" .. nextJob, spec.assignedId
        jobs[spec.id] = spec
        return true, spec
    end,
    job = function(id) return jobs[id] end,
}
SC.BaseWork = {
    craftRequirements = function(native) return native end,
    classifyItem = function(value) return value.kind == "Base.Plantain" and "medical" or "tools" end,
    withdrawFromStorage = function(actor, _, row, _, value, options)
        if options.validate() and move(row, actor, value) then return true, "base_supply_taken" end
        return false, "base_supply_changed"
    end,
    depositToStorage = function(actor, _, row, _, value)
        return move(actor, row, value) ~= nil, "base_supply_returned"
    end,
    restoreDepositToStorage = function(actor, row, _, value)
        return move(actor, row, value) ~= nil, "base_supply_returned"
    end,
}
local requirements = {
    MakePlantainPoultice = { { types = { "Base.MortarPestle" }, count = 1, keep = true },
        { types = { "Base.Plantain" }, count = 5 } },
    CarveSpear = { { types = { "Base.LongStick" }, count = 1 },
        { types = { "Base.KitchenKnife" }, count = 1, keep = true } },
}
local recipes = SC.TrapCraftWork
recipes.campRecipeStatus = function(_, name)
        if requirements[name] then
            local copy = {}
            for index, row in ipairs(requirements[name]) do
                copy[index] = { types = { row.types[1] }, count = row.count, keep = row.keep }
            end
            return true, nil, copy
        end
        return false, "camp_recipe_unknown"
    end
recipes.trapRecipeStatus = function() return false end
recipes.refreshTrapRecipeUnlocks = function() end
SC_TEST_NATIVE_STARTERS.replace({
    workActionStatus = function() return status end,
    pacingStatus = function() return pacing end,
    finishWork = function() status = nil; return true end,
    workKind = function() return status and "camp_crafting" end,
    cancelWork = function() status = nil; return true end,
    visualToken = function() end,
    startCampCraft = function(actor, intent)
        started[#started + 1] = { actor = actor, intent = intent }
        status = "active"
        return true
    end,
})
SC.Navigation = { requestAny = function(actor, stands, mode, options)
    walks[#walks + 1] = { actor = actor, stands = stands, mode = mode, options = options }
    return true, "walking"
end }
SC.Dialogue = { sayNearPlayer = function(actor, topic) said[#said + 1] = { actor = actor, topic = topic } end }
SC.Medical = { hasSplint = function() return true end }
local armed = false
SC.Combat = { weaponAvailability = function() return 0, armed and 1 or 0 end }
SC.TrapperWork = { summary = function() return { set = 0 } end }
HandcraftLogic = { new = function()
    return { findCraftSurface = function() return surface end }
end }

local Work, Camp = SC.TrapCraftWork, SC.CampCraft
local function receipt(value) return value.data.LF_TrapSupply end
local function run(actor, job, limit, stop)
    local done, reason, retry, completed
    for _ = 1, limit do
        done, reason, retry, completed = Work.update(actor, nil, job)
        if stop(done, reason, retry, completed) then break end
    end
    return done, reason, retry, completed
end

-- 1. Planning: one poultice from five shelf herbs at the nearest worktop.
check(Work.ensureCampJob(medic, residents.medic), "a medic with five plantain and a worktop plans a poultice")
local job = SC.BaseLife.campCraftJob("medic")
check(job and job.type == "camp_craft" and job.recipeId == "MakePlantainPoultice"
    and job.target.x == bench.x and job.target.y == bench.y, "the job targets the worktop square")
check(not Work.ensureCampJob(medic, residents.medic), "one camp craft job per medic")

-- 2. Borrow the exact shelf inputs, one stock transfer at a time.
for _ = 1, 6 do check(Work.update(medic, nil, job), "borrow one exact input") end
check(contains(medic, mortar) and count(medic, "Base.Plantain") == 5 and count(medical, "Base.Plantain") == 0,
    "mortar and all five plantain are in the medic's hands")
local loan = receipt(mortar)
check(loan and loan.camp == true and loan.owner == "medic" and loan.role == "medic"
    and loan.source == tools.id and loan.job == job.id, "each loan names its shelf, job, owner and role")
check(SC.PersonalItems.isProtected(mortar, guard, "base_haul"), "a borrowed mortar is not hauled away mid-craft")

-- 3. Walk to the worktop when it is out of reach.
medic.square = far
local moving, why = Work.update(medic, nil, job)
check(moving and why == "walking" and #walks == 1 and walks[1].options.action == "approach_camp_craft_surface"
    and walks[1].options.requireSameSquare == true and walks[1].options.object == surface,
    "an out-of-reach worktop is approached on foot")
check(#started == 0, "no craft starts away from the worktop")
medic.square = here

-- 4. The stock craft starts at the worktop with the exact inputs.
check(Work.update(medic, nil, job) and #started == 1, "the craft starts beside the worktop")
local intent = started[1].intent
check(intent.surface == surface and intent.recipe == "MakePlantainPoultice"
    and intent.output == "Base.PlantainCataplasm" and intent.inputs[1][1] == mortar
    and #intent.inputs[2] == 5 and intent.validate(), "stock craft receives the worktop and the exact loans")
local active, activeReason = Work.update(medic, nil, job)
check(active and activeReason == "camp_crafting" and #started == 1, "a running craft is not started twice")

-- 5. The finished poultice and the mortar go back; General takes the
-- poultice when Medical is full.
for _, herb in ipairs(herbs) do move(medic, { items = {} }, herb) end
local poultice = put(medic, item("Base.PlantainCataplasm"))
check(intent.observe(poultice) and receipt(poultice).category == "medical"
    and receipt(poultice).source == nil, "the output is marked for camp storage")
status, pacing = "completed", true
local settling, settleReason = Work.update(medic, nil, job)
check(settling and settleReason == "camp_craft_settling" and contains(medic, poultice),
    "the stock pause holds the output before any put-away")
pacing, medical.full = false, true
local done, reason, _, completed = run(medic, job, 6, function(_, value) return value == "camp_craft_restocked" end)
check(done and reason == "camp_craft_restocked" and completed, "the job completes once everything is away")
check(contains(tools, mortar) and contains(general, poultice) and not contains(medic, mortar)
    and receipt(mortar) == nil and receipt(poultice) == nil, "mortar back on Tools, poultice in General, loans cleared")
check(#said == 1 and said[1].topic == "craft.poultice.done", "the medic mentions the new poultice once")
medical.full, job.done = nil, true

-- 6. Another worker's job for the same recipe blocks a second plan.
now = now + 60000
for index = 1, 5 do herbs[index] = put(medical, item("Base.Plantain")) end
jobs.other = { id = "other", type = "camp_craft", assignedId = "someone", recipeId = "MakePlantainPoultice" }
check(not Work.ensureCampJob(medic, residents.medic) and not SC.BaseLife.campCraftJob("medic"),
    "a recipe already queued elsewhere is not planned again")
jobs.other = nil

-- 7. Stock that fills up while inputs are borrowed returns the inputs uncrafted.
now = now + 60000
check(Work.ensureCampJob(medic, residents.medic), "the medic plans the second poultice")
job = SC.BaseLife.campCraftJob("medic")
for _ = 1, 6 do Work.update(medic, nil, job) end
check(count(medic, "Base.Plantain") == 5, "the second batch of inputs is borrowed")
put(medical, item("Base.PlantainCataplasm"))
local full, fullReason = Work.update(medic, nil, job)
check(full and fullReason == "camp_craft_stock_replenished" and #started == 1,
    "a restocked camp cap stops the craft at the worktop")
done, reason, _, completed = run(medic, job, 8, function(_, _, _, value) return value end)
check(done and completed and reason == "trap_craft_supplies_settled" and count(medical, "Base.Plantain") == 5
    and contains(tools, mortar) and #medic.items == 0, "every borrowed input goes back uncrafted")
job.done = true

-- 8. An unarmed guard carves a spear and keeps it; only the knife goes back.
now = now + 60000
check(Work.ensureCampJob(guard, residents.guard), "an unarmed guard plans a spear")
job = SC.BaseLife.campCraftJob("guard")
check(job.recipeId == "CarveSpear" and job.target.x == here.x, "an in-hand craft needs no worktop")
for _ = 1, 2 do Work.update(guard, nil, job) end
check(contains(guard, knife) and contains(guard, stick), "the guard borrows the stick and the knife")
check(Work.update(guard, nil, job) and #started == 2, "the spear craft starts in hand")
intent = started[2].intent
move(guard, { items = {} }, stick)
local spear = put(guard, item("Base.SpearCrafted"))
check(intent.observe(spear) and receipt(spear) == nil, "the carved spear is not marked for storage")
status = "completed"
done, reason, _, completed = run(guard, job, 4, function(_, _, _, value) return value end)
check(done and completed and reason == "camp_craft_restocked", "the spear job completes")
check(contains(guard, spear) and contains(tools, knife) and not contains(guard, knife),
    "the guard keeps the spear and the knife goes back to Tools")
armed, job.done, now = true, true, now + 60000
check(not Work.ensureCampJob(guard, residents.guard), "an armed guard carves nothing more")
SC_TEST_REPORT = "CAMP_CRAFT_RUNNER_PASS checks=" .. checks
print(SC_TEST_REPORT)
