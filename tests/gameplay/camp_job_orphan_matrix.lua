-- SPDX-License-Identifier: MIT
local F = CampJobRestoreFixture
local SC = LivingFellows
local Life, Custody = SC.BaseLife, SC.Custody
local ProductionPersistence, ProductionRegistry = SC.Persistence, SC.Registry
local rows, diagnostics = {}, {}
local worldReady = false
SC.Persistence = { restoreStatus = function() return worldReady end }
local ordinaryPrint = print
local orphanDiagnostic = "[LivingFellows][base-job] orphan job kind settled: "
print = function(message, ...)
    if type(message) == "string" and string.sub(message, 1, #orphanDiagnostic) == orphanDiagnostic then
        diagnostics[#diagnostics + 1] = string.sub(message, #orphanDiagnostic + 1)
    end
    ordinaryPrint(message, ...)
end

local orphanId = "job:81"
local jobMarks = {
    { "refuel-or-upkeep", "LF_RefuelJobId" },
    { "refuel-or-upkeep", "LF_UpkeepJobId" },
    { "cleaning-loans", "LF_CleanToolJobId" },
    { "cleaning-loans", "LF_CleanLiquidJobId" },
    { "cleaning-loans", "LF_CleanConcentrateJobId" },
    { "cleaning-loans", "LF_CleanWaterJobId" },
    { "bandage-wash", "LF_DressingWashJob" },
    { "floor-sort", "LF_FloorSortJob" },
    { "sort-batch", "LF_SortBatchJob" },
    { "vehicle-unload", "LF_CarUnloadJob" },
    { "log-yard-bundle", "LF_LogYardBundle" },
    { "preservation", "SC_PreservationJob" },
    { "log-yard-split", "LF_LogYardSplit", function(id) return { v = 2, jobId = id, id = "unstack:1" } end },
    { "trap-supplies", "LF_TrapSupply", function(id) return { base = "base:1", job = id } end },
    { "chef-supply", "SC_ChefSupplyReceipt", function(id) return id .. ":1" end },
}
local function newItem(mark, value)
    local box = { purpose = "existing bag" }
    local data = { [mark] = value }
    local item = { id = 701, container = box, fields = data }
    function item:getModData() return self.fields end
    function item:getID() return self.id end
    function item:getContainer() return self.container end
    function item:getFullType() return "Base.RippedSheetsDirty" end
    function item:isFavorite() return false end
    return item, data, box
end

local _, base = F.setup()
local queued, liveJob = Life.enqueueJob(F.spec("preserve"))
assert(queued)
-- Normalize ordinary creation data once before comparing the cold saves.
local fresh = Life.export()
fresh.nextJobSerial = 85
assert(Life.restore(fresh))
local allocated, farmReceipt = Life.allocateFarmReceipt({
    jobId = orphanId, actorId = "worker", kind = "output", phase = "carried",
    nativeId = "701", itemType = "Base.RippedSheetsDirty", destinationCategory = "farming",
})
assert(allocated, tostring(farmReceipt))
local original = Life.export()
local candidate = Life.export()
local jobs = candidate.bases[base.id].jobs
for _, record in ipairs({
    { orphanId, "removed.example:work", "active" },
    { "job:82", "removed.example:work", "reserved" },
    { "job:83", "missing-other", "manual" },
}) do
    jobs[#jobs + 1] = { id = record[1], type = record[2], state = record[3], assignedId = "worker",
        reservedBy = "worker", leaseUntil = 200000, target = { x = 101, y = 100, z = 0 } }
end

local retained = {}
for _, row in ipairs(jobMarks) do
    local name, mark, payload = row[1], row[2], row[3] and row[3](orphanId) or orphanId
    assert(Custody.registered(name, ({
        ["refuel-or-upkeep"] = "SCBaseFuel", ["cleaning-loans"] = "SCBaseWork",
        ["bandage-wash"] = "SCBandageWashing", ["floor-sort"] = "SCFloorSort",
        ["sort-batch"] = "SCWorkTransport", ["vehicle-unload"] = "SCVehicleUnload",
        ["log-yard-bundle"] = "SCLogYard", ["log-yard-split"] = "SCLogYard",
        ["preservation"] = "SCPreserve", ["trap-supplies"] = "SCTrapCraftWork",
        ["chef-supply"] = "SCChefWork",
    })[name]), mark .. " requires its real custody owner")
    local view = "orphan:" .. mark
    Custody.define(view, {{ read = function(item) return item.fields end, steps = { name } }})
    local item, data, box = newItem(mark, payload)
    local before = F.tuple(Custody.live(item, mark), data[mark] ~= nil)
    assert(before == "2(true,true)", "pre-commit claim must remain held: " .. mark)
    retained[#retained + 1] = { mark = mark, view = view, item = item, data = data, box = box, payload = payload }
end

local source = F.encode(candidate)
local broken = Life.export()
broken.bases[base.id].jobs[#broken.bases[base.id].jobs + 1] = {
    id = "job:84", type = "removed.example:bad", state = "nonsense",
}
local refused, reason = Life.restore(broken)
assert(refused == false and #diagnostics == 0, "invalid unknown jobs still refuse restore without orphan diagnostics")
F.record(rows, "invalid-orphan", F.tuple(refused, reason))
local malformed = Life.export()
local missingRecipe = F.spec("trap_supply")
missingRecipe.recipeId = nil
malformed.bases[base.id].jobs[#malformed.bases[base.id].jobs + 1] = missingRecipe
refused, reason = Life.restore(malformed)
assert(refused == false and #diagnostics == 0, "malformed known rows must keep their original strict validation")
F.record(rows, "invalid-known", F.tuple(refused, reason))
local accepted, detail = Life.restore(candidate)
assert(accepted, tostring(detail))
assert(F.encode(candidate) == source, "restore changed its caller's document")
assert(F.encode(Life.export()) == F.encode(original), "cold settlement changed more than the orphan jobs")
assert(#diagnostics == 2, "each missing kind must be logged once")
F.record(rows, "committed", tostring(#jobs), tostring(#Life.active().jobs), F.encode(diagnostics))

local first = retained[1]
assert(Custody.live(first.item, first.mark), "outer restore may not clear a mark yet")
worldReady = true
SC.BaseLife = nil
local heldWithoutBase = Custody.live(first.item, first.mark)
assert(heldWithoutBase and first.data[first.mark] == first.payload, "missing base module must retain exact custody")
SC.BaseLife = Life
F.record(rows, "owner-module-missing", F.tuple(heldWithoutBase))
for _, entry in ipairs(retained) do
    local okay, why = Custody.check(entry.view, entry.item)
    assert(not okay and entry.data[entry.mark] == nil, "custody view must release the orphan " .. entry.mark)
    local live = Custody.live(entry.item, entry.mark)
    assert(not live and entry.item:getContainer() == entry.box, "orphan item must stay with its holder")
    local direct, data = newItem(entry.mark, entry.payload)
    assert(not Custody.live(direct, entry.mark) and data[entry.mark] == nil, "direct liveness must release the orphan")
    F.record(rows, entry.mark, F.tuple(okay, why, live), F.encode(data[entry.mark]))
end

local known, knownData = newItem("SC_PreservationJob", liveJob.id)
assert(Custody.live(known, "SC_PreservationJob") and knownData.SC_PreservationJob == liveJob.id)
F.record(rows, "living-job", F.tuple(Custody.live(known, "SC_PreservationJob")))
local historical, old = newItem("LF_LogYardSplit", { v = 1, id = "unstack:legacy", jobId = orphanId })
assert(Custody.live(historical, "LF_LogYardSplit") and old.LF_LogYardSplit.v == 1)
F.record(rows, "legacy-independent-unstack", F.tuple(Custody.live(historical, "LF_LogYardSplit")))
local receipt, receiptData = newItem("LF_WorkReceiptId", "work-receipt:held")
assert(Custody.live(receipt, "LF_WorkReceiptId") and receiptData.LF_WorkReceiptId ~= nil)
F.record(rows, "independent-work-receipt", F.tuple(Custody.live(receipt, "LF_WorkReceiptId")))

local farmItem, farmData = newItem("LF_FarmReceiptId", farmReceipt.id)
assert(Life.farmReceiptLive(farmReceipt.id)
    and SC.WorkTransport.isCargoProtected(farmItem, nil, "scavenge")
    and farmData.LF_FarmReceiptId == farmReceipt.id)
F.record(rows, "persisted-farm-recovery", F.tuple(Life.farmReceiptLive(farmReceipt.id),
    SC.WorkTransport.isCargoProtected(farmItem, nil, "scavenge")))

local newSave = Life.export()
assert(Life.restore(newSave))
assert(#diagnostics == 2 and F.encode(Life.export()) == F.encode(newSave), "a second save re-emitted orphan state or log")
local delayed, delayedData, holder = newItem("SC_PreservationJob", orphanId)
local blocked = SC.WorkTransport.isCargoProtected(delayed, nil, "scavenge")
assert(not blocked and delayedData.SC_PreservationJob == nil and delayed:getContainer() == holder,
    "the regular cargo route must admit an unloaded orphan item on the second load")
F.record(rows, "existing-cargo-route-after-second-load", F.tuple(blocked))

local otherWorld = Life.export()
local otherBase = Life.export().bases[base.id]
otherBase.id, otherBase.zones[1].id = "base:2", "zone:3"
otherBase.jobs[1].id = "job:84"
otherWorld.bases[otherBase.id] = otherBase
assert(Life.restore(otherWorld))
local dormant, dormantData = newItem("SC_PreservationJob", "job:84")
assert(Custody.live(dormant, "SC_PreservationJob") and dormantData.SC_PreservationJob == "job:84")
F.record(rows, "inactive-camp-job", F.tuple(Custody.live(dormant, "SC_PreservationJob")))
-- Every job-linked mark stays protected while its job lives in another saved
-- camp, including marks whose owner has no liveness rule of its own.
for _, row in ipairs(jobMarks) do
    local mark = row[2]
    local item, data = newItem(mark, row[3] and row[3]("job:84") or "job:84")
    local held, why = Custody.check("orphan:" .. mark, item)
    assert(held and why == "item_owner_unavailable" and data[mark] ~= nil,
        "an inactive camp's job must keep its item protected: " .. mark)
    F.record(rows, "inactive-camp:" .. mark, F.tuple(held, why))
end
otherWorld.bases[base.id].jobs[1].id = "job:84"
assert(Life.restore(otherWorld))
assert(Life.jobCustodyState("job:84") == nil and Custody.live(dormant, "SC_PreservationJob"))
F.record(rows, "ambiguous-job-id", F.tuple(Life.jobCustodyState("job:84"), Custody.live(dormant, "SC_PreservationJob")))

local _, newBase = F.setup()
local admitted, newJob = Life.enqueueJob(F.spec("preserve"))
assert(admitted and newBase)
local firstCampItem, firstCampData = newItem("SC_PreservationJob", newJob.id)
local availableInNewCamp = Life.jobCustodyState(newJob.id)
assert(availableInNewCamp == true and Custody.live(firstCampItem, "SC_PreservationJob")
    and firstCampData.SC_PreservationJob == newJob.id)
F.record(rows, "new-camp-before-first-save", F.tuple(availableInNewCamp))

SC.Persistence, SC.Registry = ProductionPersistence, ProductionRegistry
assert(ProductionPersistence.reset())
local historyKind = "missing-addon:evening-work"
local reader = {
    id = "sc-unknown-downtime-history", recruited = true,
    identity = { forename = "Nia", surname = "Cole", gender = "female", outfit = "" },
    speechColorKey = "lavender", position = { x = 100, y = 100, z = 0 },
    inventory = { schema = 2, complete = true, count = 0, roots = {}, legacy = false,
        equipment = { worn = {}, attached = {} } },
    order = { mode = "follow" },
    downtime = {
        lastCompleted = { kind = historyKind, label = "Evening task", detail = "Left on the shelf", at = 4000 },
        facts = { { activity = historyKind, completedAt = 4000, weather = "rain" } },
    },
}
local store = SC_TEST_SET_WORLD_STORE({
    document = { schema = SC.Identity.saveSchema, companions = { [reader.id] = reader },
        factionActors = {}, baseLife = original },
})
assert(ProductionPersistence.restore({}) and ProductionPersistence.isPending(reader.id))
assert(ProductionPersistence.save({}))
assert(F.encode(store.document.companions[reader.id].downtime) == F.encode(reader.downtime))
local expectedSave = F.encode(store.document)
store.document.baseLife = candidate
local savedItem, savedData, savedContainer = newItem("SC_PreservationJob", orphanId)
assert(ProductionPersistence.reset())
assert(Custody.live(savedItem, "SC_PreservationJob") and savedData.SC_PreservationJob == orphanId)
assert(ProductionPersistence.restore({}) and ProductionPersistence.restoreStatus() == true)
assert(not Custody.live(savedItem, "SC_PreservationJob") and savedData.SC_PreservationJob == nil
    and savedItem:getContainer() == savedContainer, "the restored orphan item keeps its world location")
assert(ProductionPersistence.save({}))
assert(F.encode(store.document) == expectedSave,
    "combined job and downtime restore may change only the orphan jobs in the save")
assert(#diagnostics == 4, "second independent cold restore must log the two unknown kinds")
assert(ProductionPersistence.reset() and ProductionPersistence.restore({}) and ProductionPersistence.save({}))
assert(F.encode(store.document) == expectedSave, "re-saving the settled world must preserve the complete document")
assert(#diagnostics == 4 and Life.farmReceiptLive(farmReceipt.id))
F.record(rows, "world-restore-save-restore", F.tuple(#Life.active().jobs, #diagnostics, Life.farmReceiptLive(farmReceipt.id)))

assert(Life.restore(broken) == false and Life.jobCustodyState(liveJob.id) == true
    and Life.jobCustodyState(orphanId) == false,
    "a refused direct restore must leave the previous camp authoritative")
assert(ProductionPersistence.reset())
Life.reset()
store.document.baseLife = broken
local previousDiagnostics, quarantineReports = SC.Diagnostics, 0
SC.Diagnostics = { report = function(_, _, message)
    if message == "subsystem save quarantined" then quarantineReports = quarantineReports + 1 end
end }
assert(ProductionPersistence.restore({}) and ProductionPersistence.restoreStatus() == true)
SC.Diagnostics = previousDiagnostics
assert(quarantineReports == 1 and ProductionPersistence.isSubsystemQuarantined("baseLife"))
assert(Life.create({ x = 100, y = 100, z = 0 }))
local quarantinedItem, quarantinedData = newItem("SC_PreservationJob", orphanId)
assert(Custody.live(quarantinedItem, "SC_PreservationJob")
    and quarantinedData.SC_PreservationJob == orphanId,
    "a new camp must preserve marks that might belong to quarantined camp data")
store.document.baseLife = candidate
assert(ProductionPersistence.restore({}) and not ProductionPersistence.isSubsystemQuarantined("baseLife"))
assert(not Custody.live(quarantinedItem, "SC_PreservationJob")
    and quarantinedData.SC_PreservationJob == nil,
    "a successful world restore must permit orphan mark cleanup again")

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "CAMP_JOB_ORPHANS_PASS rejected_restore=true quarantined_camp=true combined_save=true rows=" .. #rows .. " marks=" .. #jobMarks .. " diagnostics=" .. #diagnostics
