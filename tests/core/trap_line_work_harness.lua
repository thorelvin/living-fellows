-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Work = SC.TrapLineWork
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, message)
end

local function key(at) return at.x .. ":" .. at.y .. ":" .. at.z end
local function contains(items, wanted)
    for index, item in ipairs(items) do if item == wanted then return index end end
end
local function remove(items, wanted) table.remove(items, assert(contains(items, wanted))) end
local function item(kind, age)
    return { kind = kind, age = age, hunger = age and -0.13, data = {}, condition = 8,
        weight = kind == "Base.TrapCage" and 5 or 0.2 }
end
local clock, tiles, native, records = 0, {}, {}, {}
local camp, surveyLoaded, hiddenClient, shipment = true, true, nil, true
local unloadedTile, blockedEdgeAt
local carryingLimit = 12
local function weight(actor)
    local result = 0
    for _, object in ipairs(actor.items) do result = result + object.weight end
    return result
end
local function tile(x, y, z)
    if x >= 90 and not surveyLoaded then return nil end
    local at = { x = x, y = y, z = z }
    local id = key(at)
    if id == unloadedTile then return nil end
    local existing = tiles[id]
    if not existing then
        at.floor = { sprite = { name = "floors_exterior_natural_01_0" } }
        at.bodies = {}
        tiles[id] = at
    end
    return tiles[id]
end

local line = { id = "base:camp:trapline:104:100", anchor = { x = 104, y = 100, z = 0 }, sites = {}, mode = "set" }
local base = { id = "base:camp", core = tile(5, 5, 0), zones = {} }
local actor = { id = "sc-ranger", name = "Bob", items = {}, tile = base.core }
local mission = { radioSession = "set-trip", leader = { id = actor.id, actor = actor },
    homeBaseId = base.id, scout = { trapLine = line } }
local cage1, cage2, knife = item("Base.TrapCage"), item("Base.TrapCage"), item("Base.KitchenKnife")
knife.knife = true
local fresh, oldest, spare, reserved = item("Base.Carrots", 0), item("Base.Carrots", 3),
    item("Base.Carrots", 1), item("Base.Carrots", 4)
reserved.data.chef = true
local unrelated = item("Base.Unrelated")
actor.items[1] = unrelated
local tools = { id = "tools", category = "tools", items = { cage1, cage2, knife } }
local pantry = { id = "pantry", category = "fresh_food", items = { fresh, oldest, spare, reserved } }

TrapAnimals = { { type = "rabbit", traps = { ["Base.TrapCage"] = 40 },
    zone = { Forest = 12, DeepForest = 15 }, baits = { ["Base.Carrots"] = 45 } } }
TrapSystem = { getTrapZones = function(square)
    return square.x >= 100 and { Forest = "Forest" } or { TownZone = "TownZone" }
end }
STrapSystem = { instance = { getLuaObjectAt = function(_, x, y, z) return native[key({ x = x, y = y, z = z })] end } }
CTrapSystem = { instance = { getLuaObjectAt = function(_, x, y, z)
    local at = key({ x = x, y = y, z = z })
    if at ~= hiddenClient then return native[at] end
end } }
ItemTag = { BUTCHER_ANIMAL = "knife" }
isItemFresh = function(_, age) return age < 5 end

SC.GameplayUtil = {
    config = SC.Config.get,
    idOf = function(value) return value.id end,
    nowMs = function() return clock end,
    gridSquare = tile, squareKey = key,
    squareOf = function(value) return value and (value.tile or value.floor and value) end,
    position = function(value) if value then return value.x, value.y, value.z end end,
    squareStaticBlocker = function(value) return value.blocker end,
    squareOccupyingObject = function() return nil end,
    edgeBlocked = function(_, target)
        return blockedEdgeAt ~= nil and target ~= nil and key(target) == blockedEdgeAt
    end,
    squareStaticMovingObjects = function(where, visit)
        for _, body in ipairs(where and where.bodies or {}) do if visit(body) == false then break end end
    end,
    distance = function() return 1 end,
    inventory = function(who) return who.items end,
    containedInventory = function(value) return value.nested, value.nested ~= nil end,
    inventoryItems = function(items) return items or {} end,
    inventoryContains = function(items, wanted) return contains(items, wanted) ~= nil end,
    containerHasRoom = function() return true end,
    modData = function(value) return value.data end,
    itemType = function(value) return value.kind end,
    itemWeight = function(value) return value.weight end,
    carryLoad = function(who) return weight(who), carryingLimit end,
    inventoryLoad = function(who) return weight(who), 50 end,
    instanceOf = function(value, class)
        return class == "Food" and value.age ~= nil or class == "IsoDeadBody" and value.body == true
    end,
    call = function(object, method, value)
        if not object then return nil end
        if method == "getItems" then if not object.unreadable then return object, true end return nil, false end
        if method == "getStaticMovingObjects" then return object.bodies, true end
        if method == "getContainer" then return object.container, true end
        if method == "getParent" then return object.parent, true end
        if method == "getUsername" or method == "getName" then return object.name end
        if method == "setUsername" then object.name = value end
        if method == "isOutside" then return object.inside ~= true end
        if method == "getFloor" then return object.floor end
        if method == "getSprite" then return object.sprite end
        if method == "getTree" then return object.tree end
        if method == "getAge" then return object.age end
        if method == "getOffAge" then return 5 end
        if method == "getHungChange" then return object.hunger end
        if method == "getCondition" then return object.condition end
        if method == "hasTag" then return object.knife == true end
        if method == "isAnimal" then return object.body == true end
        if method == "getAnimalType" then return object.animalType end
    end,
}
SC.Expedition = { trapLineMarkerLive = function(id) return shipment and id == line.id end }
SC.BaseLife = {
    active = function() return camp and base or nil end,
    withinWorkReach = function(at) return at.x <= 16 end,
    atStorageAccess = function(at) return at.x == 7 and at.y == 5 end,
    isTrapSite = function() return false end,
    trapLine = function() return records[#records] end,
    setTrapLine = function(line)
        local copy = { id = line.id, anchor = line.anchor, sites = {} }
        for _, at in ipairs(line.sites) do
            local row = native[key(at)]
            if not row or row.object.data.LF_TrapperSite ~= line.id or row.trapType ~= at.trapType then return false end
            copy.sites[#copy.sites + 1] = { x = at.x, y = at.y, z = at.z, trapType = at.trapType }
        end
        records[#records + 1] = copy
        return true
    end,
    storageRows = function(category)
        if category == "tools" then return { tools } end
        if category == "fresh_food" then return { pantry } end
        return {}
    end,
    availableCountExact = function(row, kind)
        local count = 0
        for _, value in ipairs(row.items) do
            if value.kind == kind and not value.data.chef then count = count + 1 end
        end
        return count
    end,
    storage = function(id) return id == tools.id and tools or id == pantry.id and pantry or nil end,
    resolveContainer = function(row) return row.items end,
    storageAcceptsDeposit = function() return true end,
    foodDepositRows = function() return { pantry } end,
    depositStorageRows = function() return { tools } end,
    chefSupplyReserved = function(data) return data.chef == true end,
}
local timedDeposit, storagePose, cancelledPoses = false, nil, 0
SC.BaseWork = {
    withdrawFromStorage = function(who, _, _, source, current, options)
        if not options.validate() then return false, "withdrawal_invalid" end
        remove(source, current)
        who.items[#who.items + 1] = current
        current.container = who.items
        return true, "base_supply_taken"
    end,
    depositToStorage = function(who, state, _, destination, current, options)
        if timedDeposit and not state.visualAt then
            state.visualAt, storagePose = clock, {}
            return true, "base_storage_looting"
        end
        state.visualAt, storagePose = nil, nil
        remove(options.source or who.items, current)
        current.container = destination
        destination[#destination + 1] = current
        return true, "base_supply_returned"
    end,
}
local motion
SC.Navigation = { requestAny = function(who, candidates, _, intent)
    assert(intent.action == "expedition_trap_line")
    who.tile = candidates[1]
    motion = { goalAction = intent.action }
    return true, "walking"
end, peek = function() return motion end, cancel = function() motion = nil; return true end }

local queued, actionState
local operations, products = {}, {}
local lastBody
local function trap(at, owner)
    local row = { x = at.x, y = at.y, z = at.z, player = owner,
        trapType = "Base.TrapCage", object = { data = {} }, animal = {} }
    function row:getIsoObject() return self.object end
    native[key(at)] = row
    return row
end
SC_TEST_NATIVE_STARTERS.replace({
    workActionStatus = function(_, jobId)
        if not queued then return "none" end
        if queued.jobId ~= jobId then return "different" end
        return actionState, actionState == "failed" and "stock_rejected" or nil
    end,
    startTrapping = function(who, intent)
        assert(who == actor and not queued and intent.validate())
        queued, actionState = intent, "active"
        operations[#operations + 1] = intent.operation
        return true, "stock_started"
    end,
    finishWork = function() queued = nil; return true end,
    cancelWork = function() queued = nil; return true end,
    visualToken = function() return storagePose end,
    cancelVisualOwned = function(_, token)
        assert(token == storagePose)
        storagePose, cancelledPoses = nil, cancelledPoses + 1
        return true
    end,
})

local function stockEffect()
    if not queued or actionState ~= "active" then return end
    local action = queued
    if not action.validate() then actionState = "failed"; return end
    local k = action.operation
    if k == "place" then
        trap(action.square, actor.name)
        remove(actor.items, action.item)
    elseif k == "bait" then
        action.item.hunger = action.item.hunger + 0.05
        if action.item.hunger > -0.01 then remove(actor.items, action.item) end
        action.trap.bait, action.trap.player = action.item.kind, actor.name
    elseif k == "collect" then
        local caught = item("Base.Animal")
        caught.animalType = action.trap.animal.type == "raccoon" and "raccoonsow" or "rabdoe"
        action.trap.animal, action.trap.bait = {}, nil
        actor.items[#actor.items + 1] = caught
    elseif k == "kill" then
        remove(actor.items, action.item)
        local corpse = item("Base.CorpseAnimal")
        corpse.animalType = action.item.animalType
        actor.items[#actor.items + 1] = corpse
    elseif k == "drop" then
        remove(actor.items, action.item)
        lastBody = { body = true, data = {}, tile = action.square, animalType = action.item.animalType }
        action.square.bodies[#action.square.bodies + 1] = lastBody
    elseif k == "butcher" then
        assert(action.knife == knife)
        remove(action.body.tile.bodies, action.body)
        local meat = item(action.body.animalType == "raccoonsow" and "Base.Smallanimalmeat" or "Base.Rabbitmeat", 0)
        products[#products + 1] = meat
        actor.items[#actor.items + 1] = meat
    end
    actionState = action.observe() and "completed" or "failed"
    assert(actionState == "completed", "expected proof after " .. k)
end

local function pulse(method)
    clock = clock + 100
    local handled, result, done = Work[method](actor, line, mission)
    stockEffect()
    return handled, result, done
end
local function run(method, expected)
    local last
    for _ = 1, 140 do
        local _, reason, done = pulse(method)
        last = reason
        if done then check(reason == expected, method .. ": " .. tostring(reason)); return end
    end
    error(method .. " did not finish: " .. tostring(last))
end

local wrongWorker = { id = "another", items = {}, tile = actor.tile }
check(not Work.prepare(wrongWorker, line, mission) and #tools.items == 3,
    "only the selected expedition leader withdraws exact stock")
carryingLimit = 4
local admitted, capacity = Work.prepare(actor, line, mission)
check(not admitted and capacity == "departure_cargo_capacity" and #tools.items == 3,
    "cannot withdraw any real cage plus compatible bait above the native load limit")
carryingLimit = 6
run("prepare", "trap_line_supplies_ready")
check(contains(actor.items, cage1) and not contains(actor.items, cage2) and contains(actor.items, oldest),
    "takes a viable smaller line without accumulating overweight traps")
run("deliver", "trap_line_delivery_complete")
carryingLimit = 12
run("prepare", "trap_line_supplies_ready")
check(contains(actor.items, cage1) and contains(actor.items, cage2) and contains(actor.items, oldest)
    and contains(actor.items, spare) and contains(pantry.items, fresh) and contains(pantry.items, reserved),
    "loaded crew carries the native items, takes older bait, and leaves last and reserved bait")
check(SC.PersonalItems.isProtected(oldest, actor, "needs_consume") and Work.reserved(cage1)
    and not SC.PersonalItems.isProtected(fresh, actor, "needs_consume"),
    "expedition bait and exact cargo are protected from needs and generic work while pending")
shipment = false
check(not Work.reserved(oldest), "expired field receipts do not reserve an item forever")
shipment = true

local foreign = trap(line.anchor, "other-player")
actor.tile = tile(102, 102, 0)
surveyLoaded = false
local held, waiting = pulse("update")
check(held and waiting == "trap_line_waiting_for_square" and #operations == 0 and #records == 0,
    "an unstreamed destination can neither be built on nor registered")
surveyLoaded = true
run("update", "trap_line_field_complete")
check(#line.sites == 2 and #records == 2 and #records[2].sites == 2 and native[key(line.anchor)] == foreign,
    "only exact observed placements are registered, immediately and without claiming an older trap")
check(math.max(math.abs(line.sites[1].x - line.sites[2].x), math.abs(line.sites[1].y - line.sites[2].y)) >= 3
    and native[key(line.sites[1])].bait == "Base.Carrots" and native[key(line.sites[2])].bait == "Base.Carrots",
    "the field crew spaces and baits native forest traps")

local saved = native[key(line.sites[1])]
local wrongType = native[key(line.sites[2])]
surveyLoaded = false
saved.bait, saved.trapBait, saved.trapBaitDay = nil, "Base.Carrots", 2
wrongType.bait, wrongType.trapBait, wrongType.trapType = nil, "Base.Carrots", "Base.TrapBox"
foreign.trapBait = "Base.Carrots"
check(Work.restoreSavedBait() == 1 and Work.restoreSavedBait() == 0
    and saved.bait == "Base.Carrots" and saved.trapBaitDay == 2
    and wrongType.bait == nil and foreign.bait == nil,
    "cold startup rehydrates a verified row's existing bait alias once, leaving its age and unrelated rows alone")
saved.bait, saved.trapBait = nil, ""
wrongType.trapType, wrongType.destroyed = "Base.TrapCage", true
check(Work.restoreSavedBait() == 0 and saved.bait == nil and wrongType.bait == nil,
    "empty and destroyed stock rows do not acquire bait")
saved.bait, wrongType.bait, wrongType.destroyed = "Base.Carrots", "Base.Carrots", nil
surveyLoaded = true
actor.tile = base.core
run("deliver", "trap_line_delivery_complete")
check(contains(pantry.items, oldest) and oldest.hunger < -0.02 and contains(pantry.items, spare)
    and #actor.items == 1, "native partial bait and unused bait return as original items")

line = records[#records]
line.mode = "check"
mission = { radioSession = "check-trip", leader = mission.leader, homeBaseId = base.id, scout = { trapLine = line } }
local successful = native[key(line.sites[1])]
successful.animal, successful.player = { type = "rabbit" }, "different-bait-owner"
native[key(line.sites[2])] = nil
local replacement = item("Base.TrapCage")
tools.items[#tools.items + 1] = replacement
run("prepare", "trap_line_supplies_ready")
check(contains(actor.items, knife) and contains(actor.items, replacement), "check trips supply a real knife and replace missing gear only")
actor.tile = tile(102, 102, 0)
hiddenClient = key(line.sites[1])
local _, syncing = pulse("update")
check(syncing == "trap_line_trap_synchronizing" and successful.animal.type == "rabbit", "wait for an exact synchronized native trap")
hiddenClient = nil
local checkedFrom
SC.Expedition = { noteMapVisit = function(_, row, _, group)
    if group == "checked" then
        assert(row.siteId == line.id and SC.GameplayUtil.edgeBlocked(actor.tile, row.at) == false,
            "a real trap check records only a physically reachable edge")
        checkedFrom = actor.tile
    end
end }
blockedEdgeAt = key(line.sites[1])
local _, fenced = pulse("update")
check(fenced == "trap_line_approach_unavailable" and not checkedFrom and successful.animal.type == "rabbit",
    "a fence between the trap and its stand prevents the check and leaves the catch untouched")
blockedEdgeAt = nil
run("update", "trap_line_field_complete")
check(checkedFrom ~= nil, "a companion checks the trap once an adjacent side can be reached")
SC.Expedition = nil
check(#products == 1 and contains(actor.items, products[1]) and successful.bait == "Base.Carrots"
    and native[key(line.sites[2])].bait == "Base.Carrots",
    "check natively collects, kills, drops and butchers, re-baits and rebuilds the missing trap")
actor.tile = base.core
run("deliver", "trap_line_delivery_complete")
check(contains(pantry.items, products[1]) and contains(tools.items, knife) and actor.items[1] == unrelated,
    "food and borrowed gear go only to policy-appropriate camp stock")

local inTransit = item("Base.Animal")
inTransit.animalType = "rabdoe"
inTransit.data.LF_TrapperCarry = { base = line.id, kind = "animal", x = line.sites[1].x, y = line.sites[1].y, z = 0 }
actor.items[#actor.items + 1] = inTransit
pulse("deliver")
check(line.processing and line.processing.x < 16, "an interrupted rabbit goes to an exact real camp yard")
lastBody = nil
for _ = 1, 20 do
    pulse("deliver")
    if lastBody then break end
end
check(lastBody and Work.cancel(actor, "chunk_boundary_reload"), "interruption preserves the stock world carcass")
unloadedTile = key(lastBody.tile)
local noCargo = { items = {} }
check(Work.deliveryDisposition(noCargo, line) == "unknown", "an unloaded neighboring body square cannot prove empty custody")
local handling, waiting = Work.deliver(actor, line, mission)
check(not handling and waiting == "trap_line_waiting_for_square" and line.processing ~= nil,
    "delivery retains the saved processing position across partial chunk restore")
unloadedTile = nil
check(Work.deliveryDisposition(noCargo, line) == "pending", "streaming the neighboring chunk recovers the exact carcass")
run("deliver", "trap_line_delivery_complete")
check(not line.processing and #products == 2 and contains(pantry.items, products[2])
    and contains(tools.items, knife), "a carried rabbit after interruption finishes via native actions on a real camp yard")

successful.animal, successful.bait = { type = "raccoon" }, nil
local beforeRaccoon = #products
run("prepare", "trap_line_supplies_ready")
actor.tile = tile(102, 102, 0)
run("update", "trap_line_field_complete")
check(#products == beforeRaccoon + 1 and products[#products].kind == "Base.Smallanimalmeat"
    and successful.bait == "Base.Carrots", "a stock raccoon reaches its own butchering meat and reopens the trap")
actor.tile = base.core
run("deliver", "trap_line_delivery_complete")
check(contains(pantry.items, products[#products]) and contains(tools.items, knife),
    "the exact native raccoon output reaches the pantry and the same knife is repaid")

local packed = item("Base.Rabbitmeat", 0)
packed.data.LF_TrapperCarry = { base = line.id, kind = "meat", x = line.sites[1].x, y = line.sites[1].y, z = 0 }
local bag = item("Base.Bag_Schoolbag")
bag.nested = { packed, parent = actor }
packed.container = bag.nested
actor.items[#actor.items + 1] = bag
check(Work.deliveryDisposition(actor, line) == "pending", "packed exact food still counts as outstanding cargo")
local otherBag = item("Base.Bag_Schoolbag")
otherBag.nested = { parent = actor }
actor.items[#actor.items + 1] = otherBag
timedDeposit = true
local _, startedPose = Work.deliver(actor, line, mission)
check(startedPose == "base_storage_looting", "the exact carried source owns the storage pose")
remove(bag.nested, packed)
otherBag.nested[1], packed.container = packed, otherBag.nested
local movedEarly, cancelled = Work.deliver(actor, line, mission)
check(not movedEarly and cancelled == "trapper_cargo_changed" and cancelledPoses == 1
    and contains(otherBag.nested, packed) and not contains(pantry.items, packed),
    "moving cargo between bags cancels the old pose without transferring the newly owned item")
run("deliver", "trap_line_delivery_complete")
check(#otherBag.nested == 0 and contains(pantry.items, packed) and Work.deliveryDisposition(actor, line) == "empty",
    "settlement uses the exact bag owner and proves the obligation empty afterward")
timedDeposit = false
bag.nested.unreadable = true
check(Work.deliveryDisposition(actor, line) == "unknown", "unreadable bag inventory cannot prove delivery complete")
bag.nested.unreadable = nil

local otherWork = { jobId = "another-controller" }
queued, actionState = otherWork, "active"
local busy, reason = Work.update(actor, line, mission)
motion = { goalAction = "manual_order" }
check(not busy and reason == "trap_line_worker_busy" and Work.cancel(actor, "recall") and queued == otherWork,
    "recall leaves another controller's native action alone")
check(motion and motion.goalAction == "manual_order", "recall leaves unrelated movement alone")
Work.update(actor, line, mission)
motion = { goalAction = "expedition_trap_line" }
check(Work.cancel(actor, "recall") and motion == nil, "recall stops the exact trap approach")
queued = nil
camp = false
check(not Work.deliver(actor, line, mission), "a changed camp cannot settle another camp's receipts")

print("PASS field trap line: " .. tostring(checks))
