-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local E, Car, Integration = SC.Expedition, SC.ExpeditionCar, SC.ExpeditionIntegration
local T = INTEGRATION_TEST
local missing, known = "fixture.herbs:removed", "fixture.herbs:kept"
local function point(x, y) return { x = x, y = y, z = 0 } end
local worker, companion = T.actor("worker", "Worker", {}), T.actor("crew", "Crew", {})
local player = point(100, 100)
local registry, messages = {}, {}
local slot
for _, actor in ipairs({ worker, companion, player }) do
    actor.x, actor.y, actor.z = 106, 100, 0
    function actor:isDead() return false end
    function actor:getX() return self.x end
    function actor:getY() return self.y end
    function actor:getZ() return self.z end
    if actor.id then registry[actor.id] = { id = actor.id, actor = actor } end
end
SC.Registry.byId = function(id) return registry[id] end
SC.Registry.isValidId = function(id) return registry[id] ~= nil end
SC.Registry.isActive = function(actor, id) return registry[id] and registry[id].actor == actor end
SC.GameplayUtil.diagnostic = function(topic) messages[topic] = (messages[topic] or 0) + 1 end
SC.GameplayUtil.distance = function(a, b) return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2) end
SC.GameplayUtil.sameSquare = function(a, b)
    return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end
local campLoaded = true
local resolveStorage, inCamp = SC.BaseLife.resolveContainer, SC.BaseLife.isInside
SC.BaseLife.resolveContainer = function(...) return campLoaded and resolveStorage(...) or nil end
SC.BaseLife.isInside = function(...) return campLoaded and inCamp(...) or false end
SC.Driving = { release = function() return true end }
SC.Vehicle.prepareDriverKeyReset = function() return true end
SC.ViewSession = {
    slotSqlId = function() return 2 end,
    adopt = function(_, actor) return actor == slot end,
    owner = function() return slot and "expedition" or nil end,
    released = function() end,
}
SCSplitScreenProbe = {
    isLeader = function(actor) return actor ~= nil and actor == slot end,
    leaderSqlId = function() return 2 end,
    releaseForWorldExit = function() slot = nil return true end,
}
function getSpecificPlayer(index) return index == 0 and player or index == 1 and slot or nil end
function destroyPlayerData() end
Events = nil

local function repeatPlan(category, tripId)
    return { version = 1, tripId = tripId, kind = "search", group = "alpha",
        crew = { worker.id, companion.id }, leaderId = worker.id,
        intent = "place", placeId = "110:100:120:110", travelMode = "straight",
        request = { category = category, quantity = 16 }, hours = 1, restock = false, doctrine = "stealth" }
end
local function descriptor(category, cargo)
    local tripId = "trip:orphan-search"
    return {
        schema = 4, roster = { worker.id, companion.id }, leaderId = worker.id,
        survivors = { worker.id, companion.id }, radioSession = tripId,
        radioSequence = 1, slotSqlId = 2, homeBaseId = "camp:1", doctrine = "stealth",
        repeatPlan = repeatPlan(category, tripId),
        progressReport = { supplyCategory = category, requested = 16, collected = #cargo,
            at = 20, phase = "searching" },
        scout = {
            kind = "search", travelMode = "straight", phase = "searching",
            destination = point(110, 100), returnPoint = point(100, 100),
            legs = 2, trail = { point(100, 100), point(104, 100), point(106, 100) },
            search = { request = { category = category, quantity = 16 }, acquisitions = cargo,
                radius = 5, startedHour = 20, deadlineHour = 21 },
        },
    }
end
local function reset()
    assert(E.prepareReset())
    assert(E.reset())
    slot = nil
end
local function resume()
    local active = assert(E.current())
    slot = worker
    local resumed, reason = E.pulse()
    assert(resumed and reason == "expedition_resumed" and not active.restoring,
        "native-team handoff did not complete: " .. tostring(reason))
    assert(active.members[worker] and active.members[companion], "the recovery lost part of its roster")
    return active
end

local cargo, items = {}, {}
for index = 1, 10 do
    local item = T.item("orphan-item-" .. index, "crafting", "Base.CarKey")
    items[index] = item
    cargo[index] = { id = item.id, itemType = item.fullType, memberId = worker.id }
end
worker.inventory = T.container(items)
local storage = T.storage("orphan-stock-storage", "crafting")
local saved = descriptor(missing, cargo)
assert(E.restore(saved), "the missing category rejected the whole expedition")
local active = E.current()
assert(active.scout.kind == "scout" and active.scout.returnPoint.x == 100
    and active.lastProgressReport == nil and active.scout.search == nil and active.repeatPlan == nil,
    "the orphan kept its original cargo progress report or lost the route home")
assert(active.orphanedTrip.pendingReturn and #active.orphanedTrip.cargo == #cargo
    and saved.scout.search.request.category == missing and saved.progressReport.requested == 16,
    "discarding the report changed cargo or mutated the caller's save")
local pending = E.export()
reset()
assert(E.restore(pending) and #E.current().orphanedTrip.cargo == #cargo)
assert(messages["expedition-orphan-trip"] == 1 and messages["expedition-orphan-repeat"] == 1,
    "orphan removal logged again during pending return reload")
active = resume()
local returned, why = E.pulse()
assert(returned == true and why == "returning" and active.scout.phase == "inbound"
    and active.scout.endReason == "addon_missing" and not active.orphanedTrip.pendingReturn,
    "the missing category did not enter the ordinary walking return")

SC.ExpeditionPhases.restore(active.scout, "awaiting_player")
campLoaded = false
local captures = SC_TEST_CAPTURED_LOCALS.SCExpedition
captures.homecomingRecord()
local delivery = assert(active.integration, "physical delivery record did not survive")
assert(Integration.valid(delivery) and delivery.supplyCategory == missing and #delivery.items == #cargo,
    "physical delivery did not retain all exact receipts")
local report = assert(E._returnDebrief(nil))
assert(report.kind == "scout" and report.request == nil and report.acquisitions == nil
    and report.integration == nil and report.returnedIds == nil and report.notesReceipt == nil,
    "the orphan kept its cargo report")
assert(captures.queueDelivery(delivery, true))
Integration.update(delivery, worker)
assert(#worker.inventory.items == #cargo and #storage.container.items == 0,
    "unloaded camp changed custody of the carried items")
local delayed = E.export()
reset()
assert(E.restore(delayed))
active = resume()
assert(Integration.valid(active.integration) and #active.integration.items == #cargo,
    "out-of-range delivery could not be reloaded")
campLoaded = true
Integration.refresh(active.integration)
for index = 1, #cargo do
    T.now = T.now + 1000
    local _, reason = Integration.update(active.integration, worker)
    assert(reason == "expedition_supply_stored",
        "ordinary stock storage did not unload cargo " .. index .. ": " .. tostring(reason))
end
assert(#worker.inventory.items == 0 and #storage.container.items == #cargo,
    "ordinary storage lost or duplicated carried cargo")
reset()

-- A mapped car trip restores the real car descriptor before choosing its home leg.
local mapped = descriptor("food", {})
mapped.scout.search.request.quantity = 8
mapped.radioSession, mapped.repeatPlan, mapped.progressReport = "trip:missing-kind", nil, nil
mapped.schema, mapped.baseSchema, mapped.scout.kind = 8, 6, "fixture.trip:removed"
mapped.scout.phase, mapped.scout.travelMode = "driving_out", "drive"
mapped.scout.vehicle = { sqlId = 29, state = "driving_out", leg = "outbound",
    script = "Base.CarNormal", seats = { [worker.id] = 0, [companion.id] = 1 },
    parkingZoneId = "parking", parking = { x1 = 100, y1 = 100, x2 = 104, y2 = 104, z = 0 },
    departure = point(102, 102), home = point(100, 100), siteStop = mapped.scout.destination,
    departureFuel = 20, departureHeading = 90 }
mapped.scout.mapTarget = { kind = "search", id = "110:100:120:110" }
assert(E.restore(mapped), "the missing kind rejected the mapped car expedition")
active = resume()
assert(active.scout.vehicle.sqlId == 29 and active.scout.mapTarget == nil
    and active.orphanedTrip.id == "fixture.trip:removed", "missing-kind recovery lost car or retained old target")
local called, reason = E.pulse()
assert(called and reason == "returning_by_car" and active.scout.vehicle.leg == "home"
    and active.scout.vehicle.state == "interrupted_by_load" and not active.orphanedTrip.pendingReturn,
    "restarted car lost its native validation or failed to turn home")
reset()

local archived = {
    kind = "search", destination = point(110, 100), returnPoint = point(100, 100),
    request = { category = missing, quantity = 16 }, acquisitions = { cargo[1] },
    returnedIds = { cargo[1].id }, inventoryComplete = true, endReason = "quantity_met",
    repeatPlan = repeatPlan(missing, "trip:archived"),
}
assert(E.restore({ schema = 2, state = "idle", slotSqlId = 2, debrief = archived }))
local restored = assert(E.lastDebrief(), "historical named report was rejected")
assert(restored.request.category == missing and #restored.acquisitions == 1
    and restored.repeatPlan == nil and archived.repeatPlan,
    "unknown category preserved obsolete repeat or erased the completed report")
assert(messages["expedition-orphan-repeat"] == 2, "distinct archived repeat removal was not logged")
reset()

assert(SC.SupplyCategories.add({ id = known, label = "Gather herbs", items = { "Base.Plantain" },
    maxQuantity = 16 }))
assert(E.restore(descriptor(known, {})))
active = E.current()
assert(active.orphanedTrip == nil and active.scout.search.request.category == known
    and active.repeatPlan.request.category == known and active.lastProgressReport.supplyCategory == known,
    "registered category lost its work, report, or repeat plan")
reset()
assert(not E.restore(descriptor("unknown_stock_category", {})),
    "unknown stock category was incorrectly admitted as an orphan")
local mixed = descriptor(missing, {})
mixed.scout.wood = {}
assert(not E.restore(mixed), "mixed stock work was incorrectly admitted as an orphan")
SC_TEST_REPORT = "EXPEDITION_ORPHAN_PASS restored_crew=2 car=1 exact_cargo=10 repeated_reload=1 repeat=2"
