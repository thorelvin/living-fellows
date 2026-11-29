-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local inside, resident = { x = 25, y = 25, z = 0 }, { role = "trapper", duty = true }
local actor, base = { items = {} }, { id = "base:1", core = inside }
local tools = { category = "tools", id = "storage:tools", items = {}, reserves = {} }
local supplies = { category = "construction", id = "storage:supplies", items = {}, reserves = {} }
local known, status, now, job, pending, tried = false, nil, 100000, nil, nil, 0
local checks = 0
local function check(value, why)
    checks = checks + 1
    assert(value, "trap craft check " .. checks .. ": " .. why)
end
local function item(kind, uses)
    return { kind = kind, uses = uses, data = {}, getCurrentUses = function(self) return self.uses end }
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
            return true
        end
    end
end
local allStorage, byId = { tools, supplies }, { [tools.id] = tools, [supplies.id] = supplies }
SC.GameplayUtil = {
    call = function(object, method) return object[method] and object[method](object) end,
    nowMs = function() return now end,
    gridSquare = function() return inside end,
    squareOf = function() return inside end,
    position = function(square) return square.x, square.y, square.z end,
    inventory = function(value) return value end,
    inventoryItems = function(value) return value.items end,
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
    storageRows = function(category) return category == "tools" and { tools } or allStorage end,
    depositStorageRows = function() return { tools } end,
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
    storageItemSlice = SC.GameplayUtil.inventoryItems,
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
    restoreDepositToStorage = function(_, storage, _, value)
        return move(actor, storage, value), "base_supply_returned"
    end,
}
SC.NativeActions = {
    refreshTrapRecipeUnlocks = function() end,
    trapRecipeStatus = function(_, name) return known and name == "MakeSnareTrap", nil, {} end,
    workActionStatus = function() return status end,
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
}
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
status = "completed"
for _ = 1, 3 do check(Work.update(actor, nil, job), "deliver the exact loan or output") end
local finished, reason, _, completed = Work.update(actor, nil, job)
check(finished and reason == "trap_craft_restocked" and completed, "settled exact native output completes the job")
check(contains(tools, saw) and contains(tools, output) and contains(supplies, twine)
    and not contains(supplies, plank) and twine.uses == 3, "Tools receives real trap and saw and construction receives remaining twine")
check(saw.data.LF_TrapSupply == nil and twine.data.LF_TrapSupply == nil
    and output.data.LF_TrapSupply == nil, "settled items shed custody markers")
job, now = nil, now + 60000
check(not Work.ensureAutomaticJob(actor, resident), "existing shelf trap satisfies startup stock")
SC_TEST_REPORT = "TRAP_CRAFT_WORK_PASS checks=" .. checks
print(SC_TEST_REPORT)
