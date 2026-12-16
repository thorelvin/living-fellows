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
