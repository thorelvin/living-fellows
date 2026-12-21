-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local inside, resident = { x = 25, y = 25, z = 0 }, { role = "trapper", duty = true }
local actor, base = { items = {} }, { id = "base:1", core = inside }
function actor:getParent() return self end
local tools = { category = "tools", id = "storage:tools", items = {}, reserves = {} }
local supplies = { category = "construction", id = "storage:supplies", items = {}, reserves = {} }
local known, status, now, job, pending, tried = false, nil, 100000, nil, nil, 0
local checks = 0
local pacing = false
local function check(value, why)
    checks = checks + 1
    assert(value, "trap craft check " .. checks .. ": " .. why)
end
local function item(kind, uses)
    return { kind = kind, uses = uses, data = {}, getCurrentUses = function(self) return self.uses end,
        getContainer = function(self) return self.container end }
end
local saw, plank, twine = item("Base.Saw"), item("Base.Plank"), item("Base.Twine", 5)
tools.items[1], supplies.items[1], supplies.items[2] = saw, plank, twine
local function contains(container, target)
    for _, value in ipairs(container.items) do if value == target then return true end end
    return false
end
local function move(source, destination, target)
    for index, value in ipairs(source.items) do
        if value == target then
            table.remove(source.items, index)
            destination.items[#destination.items + 1] = value
            value.container = destination
            return true
        end
    end
end
local allStorage, byId = { tools, supplies }, { [tools.id] = tools, [supplies.id] = supplies }
local readCount = 0
SC.GameplayUtil = {
    call = function(object, method)
        if not object or type(object[method]) ~= "function" then return nil, false end
        return object[method](object), true
    end,
    nowMs = function() return now end,
    gridSquare = function() return inside end,
    squareOf = function() return inside end,
    position = function(square) return square.x, square.y, square.z end,
    inventory = function(value) return value end,
    inventoryItems = function(value) return value.items end,
    inventoryItemsDeep = function(value)
        local result = {}
        for _, entry in ipairs(value.items) do result[#result + 1] = entry end
        for _, entry in ipairs(value.bag and value.bag.items or {}) do result[#result + 1] = entry end
        return result
    end,
    listSize = function(list) return #(list or {}) end,
    each = function(list, limit, visit, offset)
        for index = offset + 1, math.min(offset + limit, #(list or {})) do
            readCount = readCount + 1
            visit(list[index])
        end
    end,
    inventoryContains = contains,
    modData = function(value) return value.data end,
    itemType = function(value) return value.kind end,
    containerHasRoom = function() return true end,
    idOf = function() return "trapper" end,
}
SC.BaseLife = {
    active = function() return base end,
    resident = function() return resident end,
    trapJobFor = function() return job end,
    trapSupplyJob = function() return job end,
    outsideNightRestricted = function() return false end,
    outdoorNightRestricted = function() return false end,
    isInside = function() return true end,
    restriction = function() return nil end,
    trapSites = function() return {} end,
    storage = function(id) return byId[id] end,
    resolveContainer = function(storage) return storage end,
    withdrawable = function(storage) return not storage.noWithdrawals end,
    storageRows = function(category)
        local matches = {}
        for _, shelf in ipairs(allStorage) do
            if not category or shelf.category == category then matches[#matches + 1] = shelf end
        end
        return matches
    end,
    depositStorageRows = function(category) return SC.BaseLife.storageRows(category) end,
    storageAcceptsDeposit = function() return true end,
    storageReserve = function(storage, kind) return storage.reserves[kind] or 0 end,
    availableCountExact = function(storage, kind)
        local count = 0
        for _, value in ipairs(storage.items) do if value.kind == kind then count = count + 1 end end
        return math.max(0, count - (storage.reserves[kind] or 0))
    end,
    enqueueJob = function(spec)
        job = spec
        job.id, job.reservedBy = "job:1", "trapper"
        return true, job
    end,
    job = function() return job end,
}
SC.BaseWork = {
    classifyItem = function(value) return value == saw and "tools" or "construction" end,
    craftRequirements = function()
        return {
            { types = { "Base.Saw" }, count = 1 },
            { types = { "Base.Plank" }, count = 1 },
            { types = { "Base.Twine" }, count = 2, uses = true },
        }
    end,
    withdrawFromStorage = function(_, _, storage, _, value, options)
        if options.validate() and move(storage, actor, value) then return true, "base_supply_taken" end
        return false, "changed"
    end,
    depositToStorage = function(_, _, storage, _, value)
        return move(actor, storage, value), "base_supply_returned"
    end,
    restoreDepositToStorage = function(_, storage, _, value, source)
        return move(source or actor, storage, value), "base_supply_returned"
    end,
}
local recipes = SC.TrapCraftWork
recipes.refreshTrapRecipeUnlocks = function() end
recipes.trapRecipeStatus = function(_, name) return known and name == "MakeSnareTrap", nil, {} end
SC_TEST_NATIVE_STARTERS.replace({
    workActionStatus = function() return status end,
    pacingStatus = function() return pacing end,
    finishWork = function() status = nil; return true end,
    workKind = function() return status and "trapping_craft" end,
    cancelWork = function() status = nil; return true end,
    visualToken = function() end,
    startTrapCraft = function(_, intent)
        tried = tried + 1
        check(intent.inputs[1][1] == saw and intent.inputs[2][1] == plank
            and intent.inputs[3][1] == twine and #intent.inputs[3] == 1, "exact saw, plank and reusable spool grouped")
        check(intent.output == "Base.TrapSnare" and intent.validate(), "native recipe admitted at the job square")
        pending, status = intent, "active"
        return true
    end,
})
SC.TrapperWork = { summary = function() return { set = 0 } end }
local Work = SC.TrapCraftWork
check(not Work.ensureAutomaticJob(actor, resident), "unknown recipe cannot withdraw supplies")
known, now = true, now + 60000
supplies.reserves["Base.Plank"] = 1
check(not Work.ensureAutomaticJob(actor, resident), "reserve blocks the only plank")
supplies.reserves["Base.Plank"], now = nil, now + 60000
check(Work.ensureAutomaticJob(actor, resident) and job.recipeId == "MakeSnareTrap", "an empty camp can craft its first trap")
check(not Work.ensureAutomaticJob(actor, resident), "one craft job owns the shortage")
for _ = 1, 3 do check(Work.update(actor, nil, job), "collect one exact supply at a time") end
check(Work.update(actor, nil, job) and job.target.started and tried == 1, "remember the accepted native action")
check(Work.update(actor, nil, job) and tried == 1, "native update does not queue another action")
resident.duty = false
check(not pending.validate(), "duty change invalidates native work")
resident.duty = true
local output = item("Base.TrapSnare")
move(actor, { items = {} }, plank)
actor.items[#actor.items + 1], twine.uses = output, 3
check(pending.observe(output), "stock native result is marked for delivery")
status, pacing = "completed", true
local waiting, waitReason = Work.update(actor, nil, job)
check(waiting and waitReason == "trap_craft_settling" and contains(actor, saw)
    and not contains(tools, output), "native completion pacing retains exact tools and output without a rejected loot request")
pacing = false
for _ = 1, 3 do check(Work.update(actor, nil, job), "deliver the exact loan or output") end
local finished, reason, _, completed = Work.update(actor, nil, job)
check(finished and reason == "trap_craft_restocked" and completed, "settled exact native output completes the job")
check(contains(tools, saw) and contains(tools, output) and contains(supplies, twine)
    and not contains(supplies, plank) and twine.uses == 3, "Tools receives real trap and saw and construction receives remaining twine")
check(saw.data.LF_TrapSupply == nil and twine.data.LF_TrapSupply == nil
    and output.data.LF_TrapSupply == nil, "settled items shed custody markers")
job, now = nil, now + 60000
check(not Work.ensureAutomaticJob(actor, resident), "existing shelf trap satisfies startup stock")

-- Every shelf needed here lay outside a single .120 rotation window, and
-- the spool also lies below the first item slice of its own shelf.
move(tools, { items = {} }, output)
local late = { category = "construction", id = "storage:late", items = {}, reserves = {} }
move(supplies, late, twine)
supplies.items[#supplies.items + 1] = plank
for index = 1, 66 do table.insert(late.items, 1, item("Base.WaterBottle")) end
allStorage = { tools }
for index = 2, 22 do
    local shelf = { category = "general", id = "storage:empty" .. index, items = {}, reserves = {} }
    if index == 11 then shelf = supplies end
    if index == 21 then shelf = late end
    allStorage[index], byId[shelf.id] = shelf, shelf
end
local passes = 0
now = now + 60000
while not job and passes < 10 do
    passes, readCount = passes + 1, 0
    Work.ensureAutomaticJob(actor, resident)
    check(readCount <= 128, "a scheduling pass reads at most four bounded item slices")
    now = now + 1500
end
check(job and job.recipeId == "MakeSnareTrap" and passes >= 4,
    "one plan combines widely separated shelves and a spool beyond the first slice")
job.target.x = 600
SC.BaseLife.isInside = function(point) return point.x == inside.x end
for _ = 1, 3 do check(Work.update(actor, nil, job), "borrow the exact planned inputs") end
check(job.target.x == inside.x, "a queued craft follows the current camp if its old work square was unmarked")

-- The loan survives a removed marking and can be returned from an owned bag.
actor.bag = { items = {}, getOutermostContainer = function() return actor end }
move(actor, actor.bag, twine)
byId[late.id], allStorage[21] = nil, allStorage[22]
table.remove(allStorage, 22)
resident.duty = false
check(SC.PersonalItems.isProtected(twine, actor, "base_haul"), "temporary off-duty Trappers keep their exact loan")
resident.role = "guard"
check(not SC.PersonalItems.isProtected(twine, actor, "base_haul") and contains(actor.bag, twine),
    "a role change releases the old claim without moving the exact item")
resident.role, resident.duty = "trapper", true
check(Work.cancel(actor, "test_cancellation", job), "settle exact craft cargo on cancellation")
check(contains(tools, saw) and contains(supplies, plank) and contains(supplies, twine)
    and twine.data.LF_TrapSupply == nil, "return an exact loan from the bag to a compatible marked shelf")

allStorage, job, now = { tools, supplies }, nil, now + 60000
check(Work.ensureAutomaticJob(actor, resident) and Work.update(actor, nil, job), "borrow the first planned tool")
supplies.category = "literature"
local hasPlank = Work.update(actor, nil, job)
check(not hasPlank and contains(supplies, plank), "relabeling a shelf revokes the pending withdrawal")
supplies.category = "construction"
check(Work.cancel(actor, "test_relabel", job), "settle inputs after a shelf is relabeled")

job, now = nil, now + 60000
check(Work.ensureAutomaticJob(actor, resident), "the re-marked shelf can supply the job")
for _ = 1, 3 do check(Work.update(actor, nil, job), "stage the exact shelf inputs") end
tools.items[#tools.items + 1] = output
local handled, replenished = Work.update(actor, nil, job)
check(handled and replenished == "trap_craft_stock_replenished" and tried == 1 and job.target.settle,
    "an intervening restock repays staged inputs without crafting another trap")
SC_TEST_REPORT = "TRAP_CRAFT_WORK_PASS checks=" .. checks
print(SC_TEST_REPORT)
