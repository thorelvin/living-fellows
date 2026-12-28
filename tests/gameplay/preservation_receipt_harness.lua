-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Life, Preserve = SC.BaseLife, SC.Preserve
local hour = 24
function getGameTime()
    return { getWorldAgeHours = function() return hour end }
end

-- Fake world objects only. Camp marking, scheduling and save validation run
-- through the production entry points.
ComponentType = { DryingCraftLogic = {} }
StartMode = { Manual = {} }
local squares = {}
function SC.GameplayUtil.gridSquare(x, y, z)
    return squares[x .. ":" .. y .. ":" .. z]
end

local function objectAt(x, name, containerType)
    local square = { x = x, y = 100, z = 0 }
    local object = { x = x, y = 100, z = 0, data = {} }
    local script = { getName = function() return name end }
    local logic = { getStartMode = function() return StartMode.Manual end }
    local container = containerType and { getType = function() return containerType end }
    function square:getObjects() return { object } end
    function object:getSquare() return square end
    function object:getObjectIndex() return 0 end
    function object:getObjectName() return name end
    function object:getModData() return self.data end
    function object:getEntityScript() return script end
    function object:getComponent(kind)
        if kind == ComponentType.DryingCraftLogic then return logic end
    end
    function object:getContainer() return container end
    function object:getContainerCount() return container and 1 or 0 end
    function object:getContainerByIndex(index) if index == 0 then return container end end
    squares[x .. ":100:0"] = square
    return object
end

local created, base = Life.create({ x = 100, y = 100, z = 0 }, "Preservation camp")
assert(created, base)
local rack = objectAt(100, "Base.Herb_Drying_Rack")
local marked, why = Preserve.markRack(rack)
assert(marked, why)
assert(Preserve.isRackMarked(rack) and #base.preserveRacks == 1,
    "camp marks one exact native drying rack")
local station = base.preserveRacks[1]

local function markStorage(x, category)
    local object = objectAt(x, "Crate", "crate")
    local accepted, row = Life.registerStorage(object, category)
    assert(accepted, row)
    return row
end

local supplies = markStorage(101, "preservation_supplies")
local reserve = markStorage(102, "preserved_reserve")
local pantry = markStorage(103, "food")
local function checkStorage()
    assert(not Life.withdrawable(Life.storage(supplies.id)) and not Life.withdrawable(Life.storage(reserve.id)),
        "ordinary camp jobs cannot withdraw dedicated supplies or the sealed reserve")
    local withdrawalRows = Life.storageRows(nil, true)
    assert(#withdrawalRows == 1 and withdrawalRows[1].id == pantry.id, "ordinary Pantry remains withdrawable")
    local inputRows = Life.storageRows("preservation_supplies")
    local outputRows = Life.depositStorageRows("preserved_reserve")
    assert(#inputRows == 1 and inputRows[1].id == supplies.id, "preservation discovers marked supplies")
    assert(#outputRows == 1 and outputRows[1].id == reserve.id, "preservation can deposit to sealed reserve")
    local ordinaryDeposits = Life.depositStorageRows()
    assert(#ordinaryDeposits == 1 and ordinaryDeposits[1].id == pantry.id,
        "ordinary storage discovery cannot put unrelated items into preservation storage")
    local reserveRow = Life.storage(reserve.id)
    local reserveContainer = Life.resolveContainer(reserveRow)
    assert(not Life.storageAcceptsDeposit(reserveRow, reserveContainer)
        and Life.storageAcceptsDeposit(reserveRow, reserveContainer, "preserve"),
        "only the preservation job can deposit to the sealed reserve")
end
checkStorage()

local chef, secondChef, helper = "chef-one", "chef-two", "helper"
for _, actorId in ipairs({ chef, secondChef, helper }) do
    local role = actorId == helper and "generalist" or "chef"
    assert(Life.restoreResident(actorId, { present = true, value = { baseId = base.id, role = role, duty = true } }))
end

local inputs, outputs = {}, {}
for index = 1, 20 do
    inputs[index] = { id = "lf-item:source-" .. index, storageId = supplies.id, group = 1 }
    outputs[index] = "lf-item:result-" .. index
end
local accepted, job = Life.enqueueJob({ type = "preserve", priority = 1, target = {
    method = "rack", phase = "gather", station = station, recipe = "DryBasil",
    produceType = "Base.Basil", outputType = "Base.BasilDried", entries = inputs,
} })
assert(accepted, job)
local jobId = job.id

local function checkInputs(target)
    assert(target.station.objectId == station.objectId and target.station.objectIndex == station.objectIndex,
        "receipt still identifies the same rack")
    assert(target.recipe == "DryBasil" and target.produceType == "Base.Basil"
        and target.outputType == "Base.BasilDried", "receipt retains its exact recipe")
    assert(#target.entries == 20, "maximum-size batch kept all inputs")
    for index, entry in ipairs(target.entries) do
        assert(entry.id == inputs[index].id and entry.storageId == supplies.id and entry.group == 1,
            "wrong input identity at " .. index)
    end
end
checkInputs(job.target)

assert(Life.claimJob(helper) == nil, "preservation does not recruit a generalist")
assert(Life.claimJob(chef) == job and Life.claimJob(secondChef) == nil, "only one Chef owns the lease")
assert(Life.touchJob(jobId, chef, "active"))
job.assignedId, job.target.phase = chef, "load"

local originalGone = SC.Lifecycle.isGone
SC.Lifecycle.isGone = function(id) return id == helper end
SC.BaseWork = {}
assert(Life.forgetGoneResident(helper))
SC.Lifecycle.isGone = originalGone
assert(job.state == "active" and job.reservedBy == chef and job.assignedId == chef,
    "retiring an unrelated resident cannot release the Chef's batch")
assert(Life.restoreResident(helper, { present = true, value = { baseId = base.id, role = "generalist", duty = true } }))

local function coldRestart()
    local saved = assert(Life.export())
    Life.reset()
    local restored, detail = Life.restore(saved)
    assert(restored, detail)
    local active = assert(Life.active())
    assert(#active.preserveRacks == 1 and active.preserveRacks[1].objectId == station.objectId
        and Life.resolveObject(active.preserveRacks[1]) == rack and Preserve.isRackMarked(rack),
        "cold restore retains the exact marked rack")
    checkStorage()
    local restoredJob = assert(Life.job(jobId))
    checkInputs(restoredJob.target)
    assert(restoredJob.state == "pending" and restoredJob.reservedBy == nil and restoredJob.leaseUntil == 0,
        "cold restore sheds the active lease")
    return restoredJob
end

job = coldRestart()
assert(job.assignedId == chef and job.target.phase == "load", "loaded supplies stay with their Chef after reload")
assert(Life.claimJob(secondChef) == nil and Life.claimJob(chef) == job, "only holder can resume a loaded batch")
job.assignedId, job.target.phase, job.target.nextCheck = nil, "drying", hour + 0.25
assert(Life.releaseJob(jobId, chef, "preserve_drying"))
assert(job.reservedBy == nil and job.state == "pending" and job.assignedId == nil, "drying frees the Chef")
assert(Life.claimJob(chef) == nil and Life.claimJob(secondChef) == nil,
    "passive drying cannot monopolize a Chef before the next check")

job = coldRestart()
assert(job.target.phase == "drying" and job.target.nextCheck == 24.25 and job.assignedId == nil,
    "cold restore retains the rack's passive drying checkpoint")
assert(Life.claimJob(secondChef) == nil, "cold restore does not wake a drying batch early")
hour = 24.25
assert(Life.claimJob(helper) == nil, "a due batch still excludes non-Chefs")
assert(Life.claimJob(secondChef) == job, "a different Chef may check the rack when drying is due")
local rackSquare = squares["100:100:0"]
squares["100:100:0"] = nil
local actor = { getInventory = function() return {} end }
local handled, blocker, terminal = Preserve.update(actor, nil, job)
assert(handled == false and blocker == "preserve_rack_unloaded" and terminal == true
    and job.target.phase == "drying", "streaming out the rack defers the same native drying batch")
assert(Life.blockJob(jobId, secondChef, blocker, 1000))
squares["100:100:0"] = rackSquare
assert(Life.retryJob(jobId) and Life.claimJob(secondChef) == job, "the same rack job resumes when its square returns")

job.target.phase, job.target.outputs = "ready", outputs
assert(Life.touchJob(jobId, secondChef, "active"))

job = coldRestart()
assert(job.target.phase == "ready" and #job.target.outputs == 20, "cold restore retains all output identities")
for index, id in ipairs(job.target.outputs) do
    assert(id == outputs[index], "wrong output identity at " .. index)
end
assert(Life.claimJob(chef) == job, "ready receipt still allows a Chef to collect after reload")

job.target.phase, job.target.collectPending = "deliver", true
job.assignedId = chef
table.remove(job.target.outputs, 1)
job = coldRestart()
assert(job.target.phase == "deliver" and job.target.collectPending and #job.target.outputs == 19
    and job.target.outputs[1] == outputs[2] and job.assignedId == chef,
    "a partial native collection keeps its next exact output and assigned Chef after reload")

local corrupt = assert(Life.export())
corrupt.bases[base.id].jobs[1].target.entries[20].id = inputs[1].id
local restored, detail = Life.restore(corrupt)
assert(not restored and tostring(detail):find(".jobs[1]", 1, true),
    "duplicated item IDs in a saved receipt are rejected")
assert(Life.job(jobId) == job, "failed restore does not replace the running document")

-- Settlement. The player can cancel a batch at any stage except while its own
-- oven is on, a Chef's role change cannot strand a batch, abandoning the camp
-- does not wait for a rack, and a gone batch's mark cannot block the next one.
local function enqueue(phase, extra, method)
    local target = { method = method or "rack", phase = phase, station = station, recipe = "DryBasil",
        produceType = "Base.Basil", outputType = "Base.BasilDried", entries = inputs, nextCheck = hour }
    for key, value in pairs(extra or {}) do target[key] = value end
    local okay, created = Life.enqueueJob({ type = "preserve", priority = 1, target = target })
    assert(okay, created)
    return created
end

-- PR01: a Chef who changes role ends the batch assigned to them.
assert(job.assignedId == chef and job.target.phase == "deliver" and Life.job(jobId) == job)
local changed, changeWhy = Life.assign(chef, "generalist", true)
assert(changed, changeWhy)
assert(Life.job(jobId) == nil, "PR01 a Chef leaving the role cannot strand the batch they carry")
assert(Life.assign(chef, "chef", true))

-- PR02: a batch the Chef only leases goes back to the queue for another Chef.
local leasedJob = enqueue("drying")
assert(Life.claimJob(chef) == leasedJob and leasedJob.reservedBy == chef and leasedJob.assignedId == nil)
assert(Life.assign(chef, "generalist", true))
assert(Life.job(leasedJob.id) == leasedJob and leasedJob.reservedBy == nil and leasedJob.state == "pending",
    "PR02 a leased rack check returns to the queue when its Chef changes role")
assert(Life.claimJob(secondChef) == leasedJob, "PR02 another Chef can take over the rack check")
assert(Life.assign(chef, "chef", true))

-- PR03: the player can cancel any batch that holds no oven.
local cancelled, cancelWhy = Life.cancelJob(leasedJob.id)
assert(cancelled == true and Life.job(leasedJob.id) == nil,
    "PR03 a leased drying batch can be cancelled: " .. tostring(cancelWhy))
local goneJobId
for _, phase in ipairs({ "gather", "load", "starting", "drying", "ready", "deliver", "review" }) do
    local batch = enqueue(phase)
    batch.assignedId = chef
    local okay, why = Life.cancelJob(batch.id)
    assert(okay == true and Life.job(batch.id) == nil,
        "PR03 the player can cancel a " .. phase .. " batch: " .. tostring(why))
    goneJobId = batch.id
end

-- PR04: a batch keeps the oven it switched on until the oven is off. An
-- oven that is no longer a stove cannot hold a batch.
local oven = objectAt(104, "Stove", "stove")
oven.__class, oven.active = "IsoStove", true
function oven:isMicrowave() return false end
function oven:Activated() return self.active end
function oven:getContainer() return { isPowered = function() return true end } end
local ovenRef = assert(Life.describeObject(oven, true))
local jarEntries = {}
for group = 1, 7 do
    jarEntries[group] = { id = "lf-item:jar-input-" .. group, storageId = supplies.id, group = group }
end
local function jarBatch()
    local batch = enqueue("heating", { station = ovenRef, recipe = "MakeJar", produceType = "Base.Tomato",
        outputType = "Base.CannedTomato", entries = jarEntries, outputs = { "lf-item:jar-output" },
        ovenOwned = true }, "jar")
    batch.assignedId = chef
    return batch
end
local hot = jarBatch()
local refused, hotWhy = Life.cancelJob(hot.id)
assert(refused == false and hotWhy == "preserve_oven_hot" and Life.job(hot.id) == hot,
    "PR04 a batch keeps the oven it switched on while it is on")
-- PR09: a group order checks the same hot-oven guard before changing anyone.
local assigned, assignWhy = Life.assign(chef, "generalist", true)
local allowed, allowWhy = Life.canChangeResidentJobs(chef, "generalist", true)
assert(assigned == false and assignWhy == "chef_hot_cook_in_progress"
    and allowed == false and allowWhy == assignWhy and Life.resident(chef).role == "chef",
    "PR09 a group role change refuses before commit while the Chef's oven is on: "
        .. tostring(allowWhy))
allowed, allowWhy = Life.canChangeResidentJobs(chef, nil, false)
assert(allowed == false and allowWhy == "chef_hot_cook_in_progress",
    "PR09 a group duty release refuses before commit while the Chef's oven is on")
oven.active = false
assert(Life.cancelJob(hot.id) and Life.job(hot.id) == nil, "PR04 once the oven is off the batch can be cancelled")
local replaced = jarBatch()
oven.__class, oven.active = "IsoObject", true
assert(Life.cancelJob(replaced.id) and Life.job(replaced.id) == nil,
    "PR04 an oven replaced by another object cannot hold the batch")

-- PR05 runs after a valid restore commits following the earlier corrupt import.
assert(Life.restore(Life.export()))
local function herb(number, mark)
    local item = { data = { SC_PreservationJob = mark }, nid = number }
    function item:getModData() return self.data end
    function item:getID() return self.nid end
    function item:getFullType() return "Base.Basil" end
    return item, SC.GameplayUtil.itemStableId(item, true)
end
local shelf, carried = {}, {}
local supplyContainer = Life.resolveContainer(Life.storage(supplies.id))
function supplyContainer:getItems() return shelf end
local chefActor = { getInventory = function() return { getItems = function() return carried end } end }
local stubs = {
    { SC, "Persistence", { restoreStatus = function() return true end } },
    { Life, "availableCountExact", function() return 1 end },
    { SC.GameplayUtil, "directInteractionAccess", function() return true, {}, "at_interaction_target" end },
    { SC.GameplayUtil, "canRemoveFromContainer", function() return true end },
    { SC.GameplayUtil, "containerHasRoom", function() return true end },
    { SC.GameplayUtil, "transferItemVerified", function(_, _, item)
        for index, value in ipairs(shelf) do
            if value == item then table.remove(shelf, index) break end
        end
        carried[#carried + 1] = item
        return true
    end },
}
for _, stub in ipairs(stubs) do stub[1][stub[2]], stub[4] = stub[3], stub[1][stub[2]] end
local function gatherBatch(itemId)
    return enqueue("gather", { entries = { { id = itemId, storageId = supplies.id, group = 1 } } })
end
assert(goneJobId and Life.job(goneJobId) == nil)
local stale, staleId = herb(4242, goneJobId)
shelf[1] = stale
local fresh = gatherBatch(staleId)
local collected, collectWhy = Preserve.update(chefActor, nil, fresh)
assert(collected == true and collectWhy == "preserve_collect_supplies" and fresh.target.phase == "gather"
    and stale.data.SC_PreservationJob == fresh.id and carried[1] == stale,
    "PR05 a gone batch's mark does not block the next batch: " .. tostring(collectWhy))
local holder = enqueue("drying")
local held, heldId = herb(4343, holder.id)
shelf[1] = held
local blocked = gatherBatch(heldId)
local _, blockedWhy = Preserve.update(chefActor, nil, blocked)
assert(blockedWhy == "preserve_needs_review" and held.data.SC_PreservationJob == holder.id and shelf[1] == held,
    "PR05 a live batch keeps its mark")
for _, stub in ipairs(stubs) do stub[1][stub[2]] = stub[4] end

-- PR07: Retry settles an uncertain batch without moving or repeating its items.
local reviewed = enqueue("review", { disturbed = true })
reviewed.assignedId = chef
local retained, retainedId = herb(4444, reviewed.id)
reviewed.target.entries = { { id = retainedId, storageId = supplies.id, group = 1 } }
local carriedIndex = #carried + 1
carried[carriedIndex] = retained
assert(Life.blockJob(reviewed.id, nil, "preserve_needs_review"))
local ended, endedJob = Life.retryJob(reviewed.id)
assert(ended == true and endedJob.id == reviewed.id and Life.job(reviewed.id) == nil
    and carried[carriedIndex] == retained and SC.GameplayUtil.itemStableId(retained) == retainedId,
    "PR07 retrying a preservation review ends the batch and leaves its exact cargo on the Chef")

local retryable = enqueue("gather")
retryable.assignedId = chef
assert(Life.blockJob(retryable.id, nil, "preserve_supplies_missing"))
assert(Life.retryJob(retryable.id) and Life.job(retryable.id) == retryable
    and retryable.state == "pending" and retryable.target.phase == "gather" and retryable.assignedId == chef,
    "PR07 an ordinary preservation retry still reopens the same batch")
assert(Life.cancelJob(retryable.id))

-- PR08: Retry uses the same owned oven safety and streaming checks as Cancel.
oven.__class, oven.active = "IsoStove", true
local hotReview = jarBatch()
hotReview.target.phase = "review"
assert(Life.blockJob(hotReview.id, nil, "preserve_needs_review"))
local retried, retryWhy = Life.retryJob(hotReview.id)
assert(retried == false and retryWhy == "preserve_oven_hot" and Life.job(hotReview.id) == hotReview
    and hotReview.state == "blocked" and oven.active,
    "PR08 retry cannot discard a review batch while its own oven is on")
local ovenSquare = squares["104:100:0"]
squares["104:100:0"] = nil
retried, retryWhy = Life.retryJob(hotReview.id)
assert(retried == false and retryWhy == "preserve_oven_unloaded" and Life.job(hotReview.id) == hotReview
    and hotReview.state == "blocked", "PR08 retry preserves the review if its own oven is unloaded")
squares["104:100:0"], oven.active = ovenSquare, false
assert(Life.retryJob(hotReview.id) and Life.job(hotReview.id) == nil,
    "PR08 once its oven is loaded and off, retry safely ends the same review")

-- A rack removed from its loaded square needs two consecutive reads.
local removedRack = enqueue("review")
local rackSquare, rackKey = rack:getSquare(), "100:100:0"
local readRack = rackSquare.getObjects
assert(not Preserve.claimable(removedRack) and removedRack.retryAt > SC.GameplayUtil.nowMs(),
    "a live rack in review keeps its batch out of the worker queue")
for index, reason in ipairs({ "camp_job_target_gone", "preserve_needs_review",
    "camp_job_target_gone", "preserve_needs_review", "camp_job_target_gone", "camp_job_target_gone" }) do
    squares[rackKey] = rackSquare
    if index == 2 then squares[rackKey] = nil end
    rackSquare.getObjects = function()
        if index == 4 then return { size = function() error("object list unavailable") end } end
        return {}
    end
    if index == 1 then
        removedRack.retryAt = SC.GameplayUtil.nowMs()
        assert(Preserve.claimable(removedRack), "a missing review rack is eligible for settlement")
    end
    local _, observed, terminal = Preserve.update(actor, nil, removedRack)
    assert(terminal and observed == reason and Life.blockJob(removedRack.id, nil, observed),
        "review rack check " .. index .. " returned " .. tostring(observed))
    assert((Life.job(removedRack.id) == nil) == (index == 6),
        "only consecutive complete absence removes a preservation batch")
end
rackSquare.getObjects, squares[rackKey] = readRack, rackSquare

-- PR06: abandoning the camp does not wait for a drying rack.
assert(Life.job(holder.id) == holder and holder.target.phase == "drying")
local abandoned, abandonWhy = Life.abandon()
assert(abandoned == true and Life.active() == nil, "PR06 the camp can be abandoned while a rack dries: "
    .. tostring(abandonWhy))
