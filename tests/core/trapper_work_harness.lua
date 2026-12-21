-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local T = SC.TrapperWork
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, message)
end

local clock, rows, tiles, jobs = 0, {}, {}, {}
local actor = { id = "trapper", name = "Bob", items = {} }
local base = { id = "camp", sites = {}, zones = {
    { kind = "area", x1 = 6, y1 = 6, x2 = 14, y2 = 14, z = 0 },
    { kind = "farm", x1 = 24, y1 = 8, x2 = 26, y2 = 12, z = 0 },
} }
local function key(point) return point.x .. "," .. point.y .. "," .. point.z end
local function tileAt(x, y, z)
    if x < 0 or y < 0 or x > 32 or y > 32 then return nil end
    local point = { x = x, y = y, z = z }
    local id = key(point)
    if not tiles[id] then
        point.floor = { sprite = { name = "floors_exterior_natural_01_0" } }
        tiles[id] = point
    end
    return tiles[id]
end
local function contains(items, object)
    for index, item in ipairs(items) do
        if item == object then return index end
    end
end
local function food(age)
    return { type = "Base.Carrots", class = "Food", age = age, data = {} }
end
local tools = { id = "tools", category = "tools", items = { { type = "Base.TrapCage", data = {} } } }
local foodShelf = { id = "food", category = "food", items = { food(1) } }
TrapAnimals = { { type = "rabbit", traps = { ["Base.TrapCage"] = 40 },
    zone = { TownZone = 2, Forest = 12 }, baits = { ["Base.Carrots"] = 45 } } }
TrapSystem = { getTrapZones = function(tile) return tile.x >= 22 and { Forest = true } or { TownZone = true } end }
STrapSystem = { instance = { getLuaObjectAt = function(_, x, y, z)
    return rows[key({ x = x, y = y, z = z })]
end } }
CTrapSystem = STrapSystem
isItemFresh = function(_, age) return age < 5 end
SC.GameplayUtil = {
    idOf = function(who) return who.id end,
    nowMs = function() return clock end,
    gridSquare = tileAt, squareKey = key,
    squareOf = function(object) return object.tile end,
    position = function(value) if value then return value.x, value.y, value.z end end,
    squareStaticBlocker = function(tile) return tile.blocker end,
    squareOccupyingObject = function() return nil end,
    edgeBlocked = function() return false end,
    squareStaticMovingObjects = function() end,
    modData = function(object) return object.data end,
    inventory = function(who) return who.items end,
    containedInventory = function() return nil, false end,
    inventoryItems = function(items) return items or {} end,
    inventoryContains = function(items, object) return contains(items, object) ~= nil end,
    containerHasRoom = function() return true end,
    itemType = function(object) return object.type end,
    instanceOf = function(object, class) return object.class == class end,
    call = function(object, method, value)
        if not object then return nil end
        if method == "getItems" then return object, true end
        if method == "getStaticMovingObjects" then return {}, true end
        if method == "isFavorite" then return object.favorite == true end
        if method == "isOutside" then return true end
        if method == "getFloor" then return object.floor end
        if method == "getSprite" then return object.sprite end
        if method == "getName" or method == "getUsername" then return object.name end
        if method == "setUsername" then object.name = value end
        if method == "getHungChange" then return -0.14 end
        if method == "getAge" then return object.age end
        if method == "getOffAge" then return 4 end
    end,
}
SC.BaseLife = {
    active = function() return base end,
    trapSites = function() return base.sites end,
    setTrapSites = function(sites) base.sites = sites; return true end,
    isTrapSite = function(at)
        for _, site in ipairs(base.sites) do if key(site) == key(at) then return true end end
        return false
    end,
    withinWorkReach = function(at) return tileAt(at.x, at.y, at.z) ~= nil end,
    atStorageAccess = function(at) return at.x == 22 and at.y == 10 end,
    trapJobFor = function() return jobs[1] end,
    trapJobAt = function(x, y, z)
        local job = jobs[1]
        if job and key(job.target) == key({ x = x, y = y, z = z }) then return job end
    end,
    job = function(id) if jobs[1] and jobs[1].id == id then return jobs[1] end end,
    enqueueJob = function(job)
        job.id, job.state, job.reservedBy = "job:1", "reserved", actor.id
        jobs[1] = job
        return true, job
    end,
    storageRows = function(category)
        if category == "tools" then return { tools } end
        if category == "food" then return { foodShelf } end
        return {}
    end,
    resolveContainer = function(row) return row.items end,
    storage = function(id) if id == "food" then return foodShelf end end,
    foodDepositRows = function() return { foodShelf } end,
    storageAcceptsDeposit = function() return true end,
    chefSupplyReserved = function(data) return data.chef == true end,
    availableCountExact = function(row, fullType)
        local count = 0
        for _, item in ipairs(row.items) do if item.type == fullType and not item.data.chef then count = count + 1 end end
        return count
    end,
}
SC.BaseWork = {
    withdrawFromStorage = function(_, _, _, items, item, guard)
        if not guard.validate() then return false, "reserved" end
        table.remove(items, assert(contains(items, item)))
        actor.items[#actor.items + 1] = item
        return true, "base_supply_taken"
    end,
    depositToStorage = function(_, _, _, items, item)
        table.remove(actor.items, assert(contains(actor.items, item)))
        items[#items + 1] = item
        return true, "base_supply_returned"
    end,
}
local action
SC_TEST_NATIVE_STARTERS.replace({
    workActionStatus = function(_, jobId)
        if action and action.queued then return action.jobId == jobId and "active" or "different" end
        return "none"
    end,
    workKind = function() return action and "trapping_" .. action.operation end,
    cancelWork = function() action = nil; return true end,
    startTrapping = function(_, intent)
        if not intent.validate() then return false, "invalid" end
        action = intent
        return true, "started"
    end,
})

for _ = 1, 100 do
    clock = clock + 2500
    T.ensureAutomaticJob(actor, { role = "trapper" })
    if jobs[1] then break end
end
local site = assert(base.sites[1])
check(site.x >= 22 and not (site.x >= 23 and site.y >= 7 and site.y <= 13),
    "autonomous planner prefers stock Forest and excludes the farm and approaches")
check(#base.sites == 4, "the bounded planner reserves a complete line in one survey")
for index, saved in ipairs(base.sites) do
    for other = 1, index - 1 do
        local previous = base.sites[other]
        check(math.max(math.abs(saved.x - previous.x), math.abs(saved.y - previous.y)) >= 3,
            "the saved trap sites leave room to walk around every cage")
    end
end
check(not T.ensureAutomaticJob(actor, { role = "trapper" }), "existing appointment prevents duplicate trap jobs")
actor.tile = tileAt(site.x - 1, site.y, site.z)
check(T.update(actor, {}, jobs[1]) and #actor.items == 1 and #tools.items == 0, "withdraws an exact cage")
check(T.update(actor, {}, jobs[1]) and action.operation == "place" and actor.name == "lf:trapper",
    "stock place action receives stable owner and exact cage")
local trap = { player = actor.name, trapType = tools.items[1] and tools.items[1].type or "Base.TrapCage",
    object = { data = {} }, animal = {} }
function trap:getIsoObject() return self.object end
rows[key(site)] = trap
table.remove(actor.items, 1)
check(action.observe() and T.summary().set == 1, "only verified native placement marks the site")
local _, _, _, done = T.update(actor, {}, jobs[1])
check(done and #foodShelf.items == 1, "leaves the last bait item in stock")
jobs[1] = nil
foodShelf.items[#foodShelf.items + 1] = food(4)
local chef = food(4.5)
chef.data.chef = true
foodShelf.items[#foodShelf.items + 1] = chef
local favorite = food(4.75)
favorite.favorite = true
foodShelf.items[#foodShelf.items + 1] = favorite
clock = clock + 3000
check(T.ensureAutomaticJob(actor, { role = "trapper" }), "spare compatible bait schedules work")
check(T.update(actor, {}, jobs[1]) and actor.items[1].age == 4 and #foodShelf.items == 3
    and T.reserved(actor.items[1]), "protects exact camp bait and skips Chef-reserved and favorite food")
check(T.update(actor, {}, jobs[1]) and action.operation == "bait", "queues the exact bait action")
trap.object.data.LF_TrapperSite = "other"
check(not action.validate(), "the queued stock bait rejects a trap that lost its camp ownership")
trap.object.data.LF_TrapperSite = base.id
trap.bait = "Base.Carrots"
check(action.observe() and T.summary().baited == 1, "observes the stock bait receipt")
check(T.update(actor, {}, jobs[1]) and #actor.items == 0 and #foodShelf.items == 4 and not T.reserved(foodShelf.items[4]),
    "returns the partially consumed bait to food storage")
local campAction = action
action = { operation = "drop", jobId = "trap-line:foreign", queued = true }
check(T.cancel(actor, "danger", jobs[1]) and action and action.jobId == "trap-line:foreign",
    "camp cancellation leaves an expedition's native trapping action alone")
action = campAction
action.queued = true
check(T.cancel(actor, "danger", jobs[1]) and action == nil, "cancels the exact camp job's native action")
SC_TEST_REPORT = "TRAPPER_WORK_PASS checks=" .. tostring(checks)
