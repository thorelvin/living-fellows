-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local FarmWork = SC.FarmWork
local F = FarmLifecycleFixture
SC_TEST_NATIVE_STARTERS.apply("FarmWork")
local checks = 0

local function check(condition, message)
    checks = checks + 1
    assert(condition, "farming lifecycle check " .. tostring(checks) .. " failed: " .. message)
end

local function fresh()
    FarmWork.reset()
    if SC.ActionSupervisor then SC.ActionSupervisor.reset(nil, "farm_fixture") end
    F.reset()
    farming_vegetableconf.props.Tomato.growBack = 2
end

local function seed(id)
    return F.item("Base.TomatoSeed", id, { category = "Food" })
end

local function can(id, amount)
    return F.item("Base.WateredCan", id, { fluidAmount = amount, fluidCapacity = 8 })
end

do
    fresh()
    local worker = F.actor("worker-removed-plot", 0, 1)
    local job = F.job("water", 1, 1, { id = "job:removed-plot", actorId = worker.id, uses = 2 })
    F.square(1, 1)
    local _, reason, terminal = FarmWork.update(worker, {}, job, {})
    check(terminal and reason == "camp_job_target_gone", "a loaded empty plot confirms the crop is gone")
    local system = CFarmingSystem.instance
    local lookup = system.getLuaObjectOnSquare
    system.getLuaObjectOnSquare = function() error("fixture: plot lookup could not read") end
    local _, uncertain, retry = FarmWork.update(worker, {}, job, {})
    system.getLuaObjectOnSquare = lookup
    check(retry and uncertain == "farm_target_unloaded", "a failed crop read cannot confirm absence")
end

-- LF-01/LF-02: active ownership survives audits and a pending return cannot settle the job.
fresh()
local actor = F.actor("worker-a", 0, 1)
local plant = F.plant({ waterLvl = 20, waterNeeded = 60 })
F.square(1, 1, plant)
local waterCan = can(10, 2)
local farmStorage, farmContainer = F.addStorage("storage:farm", "farming", { waterCan })
local waterJob = F.job("water", 1, 1, { id = "job:water", actorId = actor.id, uses = 2 })
local handled, reason = FarmWork.update(actor, {}, waterJob, {})
check(handled == true and reason == "farm_supply_taken"
        and waterCan.container == actor.inventory,
    "watering borrows the exact marked can")
FarmWork.audit(F.base)
check(waterCan.container == actor.inventory and F.restoreCalls == 0
        and F.receipts[1].phase == "borrowed",
    "an audit never takes supply from its active farm owner")
FarmWork.update(actor, {}, waterJob, {})
plant.waterLvl = 70
F.native[actor].active = false
FarmWork.update(actor, {}, waterJob, {})
F.returnMode = "pending"
handled, reason = FarmWork.update(actor, {}, waterJob, {})
check(handled == true and reason == "base_storage_looting"
        and F.completedJobs == 0 and waterCan.container == actor.inventory
        and F.receipts[1].phase == "borrowed",
    "walking or looting on return is pending, not settled")
F.returnMode = "complete"
FarmWork.update(actor, {}, waterJob, {})
check(F.completedJobs == 1 and waterCan.container == farmContainer
        and F.receipts[1].phase == "returned",
    "the job completes only after exact return settlement")

-- The stock action can leave its queue before the crop global object arrives.
fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ waterLvl = 20, waterNeeded = 60 })
F.square(1, 1, plant)
F.addStorage("storage:farm", "farming", { can(11, 2) })
waterJob = F.job("water", 1, 1, { id = "job:delayed-water", actorId = actor.id, uses = 2 })
FarmWork.update(actor, {}, waterJob, {})
handled, reason = FarmWork.update(actor, {}, waterJob, {})
check(handled == true and reason == "farm_water_started",
    "the delayed crop test starts a real watering action")
F.native[actor].active = false
handled, reason = FarmWork.update(actor, {}, waterJob, {})
check(handled == true and reason == "farm_action_verifying",
    "a native action waits briefly for the crop update")
F.clock = F.clock + 1000
plant.waterLvl = 40
handled, reason = FarmWork.update(actor, {}, waterJob, {})
check(handled == true and reason == "farm_action_complete",
    "a delayed water update completes rather than blocking the farm job")

-- A reservation restored from a save is not a live action: reclaim its can.
fresh()
actor = F.actor("worker-a", 0, 1)
local strandedCan = can(12, 2)
actor.inventory:AddItem(strandedCan)
farmStorage, farmContainer = F.addStorage("storage:farm", "farming", {})
local resumedJob = F.job("water", 1, 1, {
    id = "job:resumed-water", actorId = actor.id, uses = 2,
})
strandedCan.modData[FarmWork.ITEM_MARKER] = "farm-receipt:1"
F.receipts[1] = {
    id = "farm-receipt:1", jobId = resumedJob.id, actorId = actor.id,
    kind = "borrowed", itemType = "Base.WateredCan",
    nativeId = strandedCan.nativeId, sourceStorageId = farmStorage.id,
    phase = "borrowed",
}
FarmWork.audit(F.base)
check(strandedCan.container == farmContainer
        and F.receipts[1].phase == "returned" and F.restoreCalls == 1,
    "reload recovery returns a borrowed can even if its job remains reserved")

-- LF-02 replant variant: the shovel must be home before sow borrows a seed.
fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ state = "dead", harvestable = false })
F.square(1, 1, plant)
local shovel = F.item("Base.Shovel", 20, { tags = { DIG_PLOW = true } })
local tomatoSeed = seed(21)
farmStorage, farmContainer = F.addStorage("storage:farm", "farming", { shovel, tomatoSeed })
local replant = F.job("replant", 1, 1, {
    id = "job:replant", actorId = actor.id, cropType = "Tomato",
})
FarmWork.update(actor, {}, replant, {})
FarmWork.update(actor, {}, replant, {})
plant.state = "plow"
F.native[actor].active = false
FarmWork.update(actor, {}, replant, {})
F.returnMode = "pending"
FarmWork.update(actor, {}, replant, {})
check(shovel.container == actor.inventory and tomatoSeed.container == farmContainer,
    "a pending plow-tool return does not advance replanting")
F.returnMode = "complete"
FarmWork.update(actor, {}, replant, {})
FarmWork.update(actor, {}, replant, {})
FarmWork.update(actor, {}, replant, {})
check(F.nativeStarts[#F.nativeStarts].intent.operation == "sow"
        and F.nativeStarts[#F.nativeStarts].intent.item == tomatoSeed
        and shovel.container == farmContainer,
    "replant sowing receives the seed only after the shovel is returned")

-- LF-03: retain a selected barrel while the actor approaches it over many updates.
fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ waterLvl = 10, waterNeeded = 60 })
F.square(1, 1, plant)
local sourceSquare = F.square(2, 0, nil)
local barrel = F.waterSource(sourceSquare, true)
local emptyCan = can(30, 0)
F.addStorage("storage:farm", "farming", { emptyCan })
local refill = F.job("water", 1, 1, { id = "job:refill", actorId = actor.id, uses = 3 })
FarmWork.update(actor, {}, refill, {})
handled, reason = FarmWork.update(actor, {}, refill, {})
local requestsAfterSelection = #F.navigationRequests
check(handled == true and reason == "farm_approaching" and requestsAfterSelection == 1,
    "an empty can selects a usable water source and begins approach")
handled, reason = FarmWork.update(actor, {}, refill, {})
check(handled == true and reason == "farm_approaching"
        and #F.navigationRequests == requestsAfterSelection + 1
        and F.navigationRequests[#F.navigationRequests].square == sourceSquare,
    "the selected water source survives subsequent approach updates")
local secondSourceSquare = F.square(3, 0, nil)
F.waterSource(secondSourceSquare, true)
barrel.fluidAmount = 0
handled, reason = FarmWork.update(actor, {}, refill, {})
check(handled == true and reason == "farm_approaching"
        and F.navigationRequests[#F.navigationRequests].square == secondSourceSquare,
    "an exhausted selected source resumes bounded scanning at the next source")

-- A routine (non-emergency) watering job can refill its empty can at a sink.
fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ waterLvl = 10, waterNeeded = 60 })
F.square(1, 1, plant)
local sinkSquare = F.square(2, 0, nil)
local sink = F.waterSource(sinkSquare, false)
function sink:getObjectName() return "Sink" end
emptyCan = can(31, 0)
F.addStorage("storage:farm", "farming", { emptyCan })
refill = F.job("water", 1, 1, {
    id = "job:sink-refill", actorId = actor.id, uses = 3,
})
handled, reason = FarmWork.update(actor, {}, refill, {})
check(handled == true and reason == "farm_supply_taken"
        and emptyCan.container == actor.inventory,
    "a real Build 42 watering can is borrowed for a routine water job")
for _ = 1, 20 do
    handled, reason = FarmWork.update(actor, {}, refill, {})
    if reason == "farm_approaching" then break end
end
check(handled == true and reason == "farm_approaching"
        and F.navigationRequests[#F.navigationRequests].square == sinkSquare,
    "routine watering selects a clean sink when no tainted source exists")
actor.x, actor.y = 1, 1
handled, reason = FarmWork.update(actor, {}, refill, {})
check(handled == true and reason == "farm_approaching"
        and #F.nativeStarts == 0,
    "a diagonal shower approach cannot begin a native fill")
actor.x, actor.y = 1, 0
actor.preciseX, actor.preciseY = 1.01, 0.5
handled, reason = FarmWork.update(actor, {}, refill, {})
check(handled == true and reason == "farm_approaching"
        and #F.nativeStarts == 0,
    "standing at the far edge of the shower use tile still approaches")
actor.preciseX = 1.23
check(FarmWork._approachForHarness(actor,sinkSquare,sink)=="arrived",
    "a native settled use position is accepted without endless micro-moves")
actor.preciseX = 1.5
handled, reason = FarmWork.update(actor, {}, refill, {})
check(handled == true and F.nativeStarts[#F.nativeStarts].intent.operation == "fill_water"
        and F.nativeStarts[#F.nativeStarts].intent.item == emptyCan
        and F.nativeStarts[#F.nativeStarts].intent.object == sink,
    "the can is filled at the sink through the native action")

fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ waterLvl = 10, waterNeeded = 60 })
F.square(1, 1, plant)
local fullCan = can(32, 8)
F.addStorage("storage:farm", "farming", { fullCan })
local waterReach = F.job("water", 1, 1, {
    id = "job:water-reach", actorId = actor.id, uses = 2,
})
FarmWork.update(actor, {}, waterReach, {})
actor.preciseX, actor.preciseY = 0.01, 1.5
handled, reason = FarmWork.update(actor, {}, waterReach, {})
check(handled == true and reason == "farm_approaching"
        and #F.nativeStarts == 0,
    "watering waits at the far edge of a neighboring plot tile")
actor.preciseX = 0.5
handled, reason = FarmWork.update(actor, {}, waterReach, {})
check(handled == true and F.nativeStarts[#F.nativeStarts].intent.operation == "water",
    "watering begins after the farmer closes to the crop")
SFarmingSystem = { instance = {
    getLuaObjectOnSquare = function() return plant end,
} }
local waterCommands = 0
SFarmingSystemCommands = { water = function(_, args)
    waterCommands = waterCommands + 1
    plant.waterLvl = plant.waterLvl + args.uses * 10
end }
F.native[actor].active = false
fullCan.fluidAmount = fullCan.fluidAmount - 0.2
handled, reason = FarmWork.update(actor, {}, waterReach, {})
check(handled == true and reason == "farm_action_verifying"
        and plant.waterLvl == 10 and waterCommands == 0,
    "a spent water use waits for the stock global-object update")
F.clock = F.clock + 3000
handled, reason = FarmWork.update(actor, {}, waterReach, {})
check(handled == true and reason == "farm_action_complete"
        and plant.waterLvl == 20 and waterCommands == 1,
    "single-player watering reconciles one consumed use after the native action")
FarmWork.update(actor, {}, waterReach, {})
check(plant.waterLvl == 20 and waterCommands == 1,
    "completed watering never applies the same use twice")
SFarmingSystem, SFarmingSystemCommands = nil, nil

fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ waterLvl = 10, waterNeeded = 60 })
F.square(1, 1, plant)
local useTile = F.square(0, 1, nil)
fullCan = can(33, 8)
F.addStorage("storage:farm", "farming", { fullCan })
waterReach = F.job("water", 1, 1, {
    id = "job:water-micro", actorId = actor.id, uses = 2,
})
FarmWork.update(actor, {}, waterReach, {})
actor.preciseX, actor.preciseY = 0.02, 1.5
local originalTargets = LivingFellows.Navigation.interactionTargets
LivingFellows.Navigation.interactionTargets = function() return { useTile } end
local microIntent
LivingFellows.Navigation.request = function(_, target, _, intent)
    microIntent = intent
    return true, "moving_formation_intercept"
end
handled, reason = FarmWork.update(actor, {}, waterReach, {})
check(handled == true and reason == "moving_formation_intercept"
        and microIntent.movingFormation == true
        and microIntent.interceptPosition.x == 0.5
        and #F.nativeStarts == 0,
    "a farmer on the far edge of the correct use tile makes a checked short move")
LivingFellows.Navigation.interactionTargets = originalTargets
LivingFellows.Navigation.request = nil

-- LF-04: cancelling a supply-free harvest stops its live native action.
fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant()
F.square(1, 1, plant)
F.addStorage("storage:food", "fresh_food", {})
local harvest = F.job("harvest", 1, 1, {
    id = "job:harvest", actorId = actor.id, cropType = "Tomato",
})
FarmWork.update(actor, {}, harvest, {})
check(F.native[actor] and F.native[actor].active == true,
    "harvest starts with only fresh food storage marked")
local canLeave, leaveReason = FarmWork.canCancelActor(actor)
check(canLeave == false and leaveReason == "farm_recovery_pending",
    "camp preflight retains the reason for a worker with an active harvest")
local cancelled = FarmWork.cancelJob(harvest.id, "test_cancel")
check(cancelled == true and F.nativeCancels == 1 and F.native[actor] == nil,
    "harvest cancellation verifies the native action is stopped")

fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant()
local completedHarvestSquare = F.square(1, 1, plant)
local foodStorage, foodContainer = F.addStorage("storage:food", "food", {})
harvest = F.job("harvest", 1, 1, {
    id = "job:completed-harvest", actorId = actor.id, cropType = "Tomato",
})
FarmWork.update(actor, {}, harvest, {})
local cancelledTomato = F.item("Base.Tomato", 32,
    { category = "Food", offAgeMax = 5 })
actor.inventory:AddItem(cancelledTomato)
F.native[actor].active = false
completedHarvestSquare.plant = nil
cancelled, reason = FarmWork.cancelJob(harvest.id, "test_cancel_after_completion")
check(cancelled == false and reason == "farm_recovery_pending"
        and F.receipts[1].phase == "recovery"
        and cancelledTomato.modData.LF_FarmReceiptId == F.receipts[1].id,
    "cancellation reconciles a just-completed harvest before releasing tracking")
FarmWork.audit(F.base)
cancelled = FarmWork.cancelJob(harvest.id, "test_cancel_after_recovery")
check(cancelled == true and cancelledTomato.container == foodContainer
        and F.receipts[1].phase == "delivered",
    "a reconciled cancelled harvest recovers its exact output before cancellation settles")

-- LF-05: a resumed checkpoint can only reconcile against its original actor.
fresh()
local original = F.actor("worker-a", 0, 1)
local replacement = F.actor("worker-b", 0, 1)
local axe = F.item("Base.Axe", 40)
local personalFood = F.item("Base.CannedBeans", 41, { category = "Food" })
replacement.inventory:AddItem(axe)
replacement.inventory:AddItem(personalFood)
F.square(1, 1, nil)
F.addStorage("storage:food", "food", {})
local resumed = F.job("harvest", 1, 1, {
    id = "job:resumed", actorId = replacement.id, cropType = "Tomato",
    harvestStarted = true, harvestActorId = original.id, harvestBeforeIds = "|1|",
})
handled, reason = FarmWork.update(replacement, {}, resumed, {})
check(handled == false and reason == "farm_harvest_actor_mismatch"
        and #F.receipts == 0 and axe.modData.LF_FarmReceiptId == nil
        and personalFood.modData.LF_FarmReceiptId == nil,
    "a replacement worker's inventory is never classified as harvest output")
local modifier, eligible = FarmWork.jobModifier(replacement.id, resumed, nil,
    { actor = replacement })
check(eligible == false and modifier == 0,
    "a saved harvest checkpoint remains reserved logically for its original actor")

-- LF-06: reconcile original-worker produce before the missing-plant guard.
fresh()
original = F.actor("worker-a", 0, 1)
local oldItem = F.item("Base.Hammer", 50)
local tomato = F.item("Base.Tomato", 51, { category = "Food" })
oldItem.modData.LF_ItemStableId = "saved-old-item"
tomato.modData.LF_ItemStableId = "harvest-output-item"
original.inventory:AddItem(oldItem)
original.inventory:AddItem(tomato)
F.square(1, 1, nil)
F.addStorage("storage:food", "food", {})
resumed = F.job("harvest", 1, 1, {
    id = "job:resume-original", actorId = original.id, cropType = "Tomato",
    harvestStarted = true, harvestActorId = original.id,
    harvestBaselineVersion = 1, harvestBeforeStableIds = "|saved-old-item|",
})
handled, reason = FarmWork.update(original, {}, resumed, {})
check(handled == true and reason == "farm_harvest_recovered" and #F.receipts == 1
        and F.receipts[1].kind == "output" and F.receipts[1].nativeId == 51,
    "a completed harvest reconciles exact plausible output even when the plant vanished")
check(oldItem.modData.LF_FarmReceiptId == nil and tomato.modData.LF_FarmReceiptId ~= nil,
    "harvest recovery excludes pre-existing personal inventory")

-- LF-07: a rotating cursor prevents early unavailable receipts starving later work.
fresh()
actor = F.actor("worker-a", 0, 1)
F.square(1, 1, nil)
local validStorage, validContainer = F.addStorage("storage:valid", "farming", {})
for index = 1, 5 do
    local item = F.item("Base.Tool" .. tostring(index), 60 + index)
    actor.inventory:AddItem(item)
    item.modData.LF_FarmReceiptId = "farm-receipt:" .. tostring(index)
    F.receipts[#F.receipts + 1] = {
        id = item.modData.LF_FarmReceiptId, jobId = "job:gone", actorId = actor.id,
        kind = "borrowed", itemType = item.fullType,
        sourceStorageId = index == 5 and validStorage.id or "storage:missing" .. tostring(index),
        phase = "recovery",
    }
end
FarmWork.audit(F.base)
FarmWork.audit(F.base)
check(F.receipts[5].phase == "returned" and #validContainer.items == 1,
    "failed early recoveries cannot starve a later recoverable receipt")

-- LF-08: physical plot identity, not zone identity, owns exclusivity.
fresh()
plant = F.plant()
F.square(1, 1, plant)
F.addStorage("storage:food", "food", {})
F.base.zones = {
    { id = "zone:area", kind = "area", x1 = 0, y1 = 0, x2 = 3, y2 = 3, z = 0 },
    { id = "zone:farm-a", kind = "farm", x1 = 1, y1 = 1, x2 = 1, y2 = 1, z = 0 },
    { id = "zone:farm-b", kind = "farm", x1 = 1, y1 = 1, x2 = 1, y2 = 1, z = 0 },
}
FarmWork.audit(F.base)
FarmWork.audit(F.base)
check(#F.base.jobs == 1,
    "overlapping farm zones enqueue at most one mutation job for a physical plot")
local originalZone = F.base.jobs[1].target.zoneId
FarmWork.cancelZone(originalZone)
check(F.base.jobs[1].target.zoneId ~= originalZone,
    "removing one overlapping zone rehomes the still-valid plot job")

fresh()
F.base.zones = {
    { id = "zone:area", kind = "area", x1 = 0, y1 = 0, x2 = 3, y2 = 3, z = 0 },
    { id = "zone:farm-a", kind = "farm", x1 = 1, y1 = 1, x2 = 2, y2 = 1, z = 0 },
    { id = "zone:farm-b", kind = "farm", x1 = 1, y1 = 1, x2 = 1, y2 = 1, z = 0 },
}
local movable = F.job("water", 1, 1, { zoneId = "zone:farm-a" })
local blocked = F.job("water", 2, 1, { zoneId = "zone:farm-a" })
F.receipts[#F.receipts + 1] = {
    id = "receipt:blocked-zone", jobId = blocked.id, phase = "recovery",
}
local removed, removeReason = FarmWork.cancelZone("zone:farm-a")
check(removed == false and removeReason == "farm_recovery_pending"
        and movable.target.zoneId == "zone:farm-a"
        and blocked.target.zoneId == "zone:farm-a",
    "a later farm recovery refusal leaves every earlier job on its original zone")

-- A busy job that only moves to an overlapping zone keeps its farmer working
-- and does not block removing the zone it leaves.
fresh()
F.base.zones = {
    { id = "zone:area", kind = "area", x1 = 0, y1 = 0, x2 = 3, y2 = 3, z = 0 },
    { id = "zone:farm-a", kind = "farm", x1 = 1, y1 = 1, x2 = 2, y2 = 1, z = 0 },
    { id = "zone:farm-b", kind = "farm", x1 = 1, y1 = 1, x2 = 1, y2 = 1, z = 0 },
}
actor = F.actor("worker-a", 0, 1)
F.square(1, 1, F.plant())
F.addStorage("storage:food", "food", {})
local busyMovable = F.job("harvest", 1, 1, {
    id = "job:busy-movable", zoneId = "zone:farm-a", actorId = actor.id,
    cropType = "Tomato",
})
FarmWork.update(actor, {}, busyMovable, {})
local busyBefore = F.native[actor] and F.native[actor].active == true
local idleCancelled = F.job("water", 2, 1, { zoneId = "zone:farm-a" })
local movedOk, movedReason = FarmWork.cancelZone("zone:farm-a")
check(busyBefore and movedOk == true and busyMovable.target.zoneId == "zone:farm-b"
        and F.native[actor] ~= nil,
    "a busy job that only moves zones does not block removing the old zone: "
        .. tostring(movedOk) .. "/" .. tostring(movedReason))

-- LF-09: destructive harvest rechecks the live seed-preservation condition.
fresh()
farming_vegetableconf.props.Tomato.growBack = nil
plant = F.plant({ hasSeeds = false })
F.square(1, 1, plant)
local seeds = { seed(71), seed(72), seed(73) }
local seedStorage, seedContainer = F.addStorage("storage:farm", "farming", seeds)
F.addStorage("storage:food", "food", {})
local queued, guardedHarvest = FarmWork.audit(F.base)
check(queued == true and guardedHarvest.target.cropType == "Tomato",
    "scan records crop identity on a protected harvest")
seedContainer.items = {}
actor = F.actor("worker-a", 0, 1)
guardedHarvest.state, guardedHarvest.reservedBy = "active", actor.id
handled, reason = FarmWork.update(actor, {}, guardedHarvest, {})
check(handled == false and reason == "farm_seed_reserve_changed"
        and #F.nativeStarts == 0 and plant.harvestable == true,
    "harvest cannot start after its protective seed reserve disappears")

-- LF-11: farm startup must acquire WORK ownership before stopping movement,
-- equipping supply, or queueing a native action.
fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ state = "plow", harvestable = false })
F.square(1, 1, plant)
tomatoSeed = seed(80)
F.addStorage("storage:farm", "farming", { tomatoSeed })
local sowJob = F.job("sow", 1, 1, {
    id = "job:steering-race", actorId = actor.id, cropType = "Tomato",
})
FarmWork.update(actor, {}, sowJob, {})
local playerToken = assert(SC.ActionSupervisor.begin(actor, {
    owner = "player_control", action = "steer",
    priority = SC.ActionSupervisor.Priority.PLAYER,
    phase = "approaching", deadlines = { approaching = 0 }, ignoreRetry = true,
}))
handled, reason = FarmWork.update(actor, {}, sowJob, {})
check(handled == false and string.find(tostring(reason), "actor_owned_by", 1, true) ~= nil
        and #F.nativeStarts == 0 and F.nativeStops == 0
        and SC.ActionSupervisor.isCurrent(playerToken),
    "a current steering owner blocks farm stop/equip/queue side effects")
SC.ActionSupervisor.cancel(actor, "fixture_release", nil, true)
handled, reason = FarmWork.update(actor, {}, sowJob, {})
check(handled == true and reason == "farm_sow_started"
        and #F.nativeStarts == 1 and F.nativeStops == 1
        and SC.ActionSupervisor.current(actor) == nil,
    "farm startup acquires, commits, verifies, and releases one WORK transaction")

-- LF-18: seed reserve counts only plots still covered by the current Farm-zone
-- union, while overlapping coverage and failed removal remain intact.
fresh()
farming_vegetableconf.props.Tomato.growBack = nil
F.base.zones = {
    { id = "zone:area", kind = "area", x1 = 0, y1 = 0, x2 = 30, y2 = 30, z = 0 },
    { id = "zone:farm-a", kind = "farm", x1 = 1, y1 = 1, x2 = 1, y2 = 1, z = 0 },
    { id = "zone:farm-b", kind = "farm", x1 = 2, y1 = 1, x2 = 2, y2 = 1, z = 0 },
}
F.square(1, 1, F.plant({ hasSeeds = false }))
F.square(2, 1, F.plant({ hasSeeds = false }))
FarmWork.audit(F.base)
check(FarmWork._nonGrowbackPlotsForTests("Tomato") == 2,
    "seed reserve census records both currently zoned non-growback plots")
table.remove(F.base.zones, 2)
FarmWork.zoneRemoved("zone:farm-a")
check(FarmWork._nonGrowbackPlotsForTests("Tomato") == 1,
    "successful zone removal prunes an uncovered plot from the seed reserve")

fresh()
farming_vegetableconf.props.Tomato.growBack = nil
F.base.zones = {
    { id = "zone:area", kind = "area", x1 = 0, y1 = 0, x2 = 30, y2 = 30, z = 0 },
    { id = "zone:farm-a", kind = "farm", x1 = 1, y1 = 1, x2 = 1, y2 = 1, z = 0 },
    { id = "zone:farm-b", kind = "farm", x1 = 1, y1 = 1, x2 = 1, y2 = 1, z = 0 },
}
F.square(1, 1, F.plant({ hasSeeds = false }))
FarmWork.audit(F.base)
table.remove(F.base.zones, 2)
FarmWork.zoneRemoved("zone:farm-a")
check(FarmWork._nonGrowbackPlotsForTests("Tomato") == 1,
    "removing one overlapping Farm zone preserves the plot covered by another")
local blockedZoneJob = F.job("harvest", 1, 1, {
    id = "job:blocked-zone-remove", zoneId = "zone:farm-b", actorId = "gone",
    cropType = "Tomato",
})
F.receipts[#F.receipts + 1] = {
    id = "farm-receipt:blocked", jobId = blockedZoneJob.id,
    kind = "output", phase = "recovery",
}
local removed, removeReason = FarmWork.cancelZone("zone:farm-b")
check(removed == false and removeReason == "farm_recovery_pending"
        and FarmWork._nonGrowbackPlotsForTests("Tomato") == 1,
    "a rejected zone removal does not prune seed-reserve observations early")
F.base = { zones = {
    { id = "zone:new-area", kind = "area", x1 = 10, y1 = 10, x2 = 20, y2 = 20, z = 0 },
    { id = "zone:new-farm", kind = "farm", x1 = 11, y1 = 11, x2 = 11, y2 = 11, z = 0 },
}, jobs = {}, storages = {}, farm = { recoveryCursor = 1 } }
check(FarmWork._nonGrowbackPlotsForTests("Tomato") == 0,
    "switching bases invalidates the former base's known-plot cache")

-- LF-19: storage searches and seed census continue beyond the first bounded
-- slice, restart on mutation, and never turn an incomplete scan into absence.
fresh()
SC.Config._setForTests("campStorageItemBudget", 80)
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ state = "plow", harvestable = false })
F.square(1, 1, plant)
local deepItems = {}
for index = 1, 80 do deepItems[index] = F.item("Base.Junk" .. tostring(index), 100 + index) end
tomatoSeed = seed(181)
deepItems[81] = tomatoSeed
F.addStorage("storage:deep", "farming", deepItems)
sowJob = F.job("sow", 1, 1, {
    id = "job:deep-seed", actorId = actor.id, cropType = "Tomato",
})
handled, reason = FarmWork.update(actor, {}, sowJob, {})
check(handled == true and reason == "farm_supply_scanning"
        and tomatoSeed.container ~= actor.inventory,
    "the first bounded storage slice reports incomplete rather than missing")
handled, reason = FarmWork.update(actor, {}, sowJob, {})
check(handled == true and reason == "farm_supply_taken"
        and tomatoSeed.container == actor.inventory,
    "the next slice finds and borrows an exact supply at position 81")

fresh()
SC.Config._setForTests("campStorageItemBudget", 80)
local censusItems = {}
for index = 1, 80 do censusItems[index] = F.item("Base.CensusJunk" .. tostring(index), 300 + index) end
censusItems[81], censusItems[82], censusItems[83] = seed(381), seed(382), seed(383)
local _, censusContainer = F.addStorage("storage:census", "farming", censusItems)
local count, complete = FarmWork._seedCountForTests("Tomato")
check(count == nil and complete == false,
    "seed reserve census exposes its incomplete first slice")
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == 3 and complete == true,
    "completed seed census includes every seed beyond the old 80-item prefix: count="
        .. tostring(count) .. " complete=" .. tostring(complete))
local addedSeed = seed(384)
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == nil and complete == false,
    "a new bounded census begins without reusing a stale completed count")
censusContainer:AddItem(addedSeed)
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == nil and complete == false,
    "container mutation invalidates and restarts the bounded seed census")
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == 4 and complete == true,
    "the restarted census converges on the mutated exact count")

fresh()
SC.Config._setForTests("campStorageItemBudget", 80)
local replacedItems = {}
for index = 1, 80 do
    replacedItems[index] = F.item("Base.EndpointJunk" .. tostring(index), 500 + index)
end
F.addStorage("storage:endpoint", "farming", replacedItems)
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == nil and complete == false,
    "an endpoint census can pause exactly at the old container boundary")
local replacementItems = { seed(700) }
for index = 2, 80 do
    replacementItems[index] = F.item("Base.ReplacementJunk" .. tostring(index), 700 + index)
end
F.storageContainers["storage:endpoint"] = F.container(replacementItems)
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == nil and complete == false,
    "replacing a marked container with the same-sized endpoint restarts the census")
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == 1 and complete == true,
    "the restarted endpoint census includes items before the old cursor")

-- LF-26/LF-30: harvest attribution scans the complete inventory tree and uses
-- persistence-stable item identities instead of runtime native ids.
fresh()
SC.Config._setForTests("campStorageItemBudget", 80)
actor = F.actor("worker-a", 0, 1)
plant = F.plant()
local largeHarvestSquare = F.square(1, 1, plant)
F.addStorage("storage:food", "food", {})
local nestedOld = F.item("Base.Tomato", 9001, { category = "Food" })
local bag = F.item("Base.Bag", 9002, { inventory = F.container({ nestedOld }) })
for index = 1, 255 do actor.inventory:AddItem(F.item("Base.Old" .. tostring(index), 9002 + index)) end
actor.inventory:AddItem(bag)
harvest = F.job("harvest", 1, 1, {
    id = "job:large-harvest", actorId = actor.id, cropType = "Tomato",
})
for _ = 1, 4 do handled, reason = FarmWork.update(actor, {}, harvest, {}) end
check(F.native[actor] and F.native[actor].active == true
        and harvest.target.harvestBaselineVersion == 1,
    "a resumable baseline reaches all root items and nested bags before harvest starts")
local lateTomato = F.item("Base.Tomato", 9999, { category = "Food" })
actor.inventory:AddItem(lateTomato)
F.native[actor].active = false
largeHarvestSquare.plant = nil
handled, reason = FarmWork.update(actor, {}, harvest, {})
check(handled == true and harvest.target.harvestStarted == true
        and lateTomato.modData.LF_FarmReceiptId == nil,
    "an incomplete post-harvest census preserves its checkpoint and attributes nothing early")
for _ = 1, 4 do
    handled, reason = FarmWork.update(actor, {}, harvest, {})
    if lateTomato.modData.LF_FarmReceiptId ~= nil then break end
end
check(lateTomato.modData.LF_FarmReceiptId ~= nil
        and nestedOld.modData.LF_FarmReceiptId == nil
        and harvest.target.harvestStarted == nil,
    "the completed full census adopts only the new plausible output after the old 256-item limit: "
        .. tostring(reason) .. " late=" .. tostring(lateTomato.modData.LF_FarmReceiptId)
        .. " old=" .. tostring(nestedOld.modData.LF_FarmReceiptId)
        .. " started=" .. tostring(harvest.target.harvestStarted))

fresh()
original = F.actor("worker-a", 0, 1)
local legacyTomato = F.item("Base.Tomato", 17, { category = "Food" })
original.inventory:AddItem(legacyTomato)
F.square(1, 1, nil)
F.addStorage("storage:food", "food", {})
resumed = F.job("harvest", 1, 1, {
    id = "job:legacy-baseline", actorId = original.id, cropType = "Tomato",
    harvestStarted = true, harvestActorId = original.id, harvestBeforeIds = "|16|",
})
handled, reason = FarmWork.update(original, {}, resumed, {})
check(handled == false and reason == "farm_harvest_baseline_unresolved"
        and legacyTomato.modData.LF_FarmReceiptId == nil,
    "a count/native-id legacy checkpoint fails closed instead of adopting old inventory")

-- LF-27: output storage honours deposit policy in normal recovery; borrowed
-- exact returns remain a distinct contract.
fresh()
actor = F.actor("worker-a", 0, 1)
local recoveredTomato = F.item("Base.Tomato", 10001, { category = "Food" })
actor.inventory:AddItem(recoveredTomato)
local rejectedStorage, rejectedContainer = F.addStorage("storage:no-deposit", "food", {})
rejectedStorage.deposits = false
local acceptedStorage, acceptedContainer = F.addStorage("storage:deposit", "food", {})
recoveredTomato.modData.LF_FarmReceiptId = "farm-receipt:deposit-policy"
F.receipts[#F.receipts + 1] = {
    id = recoveredTomato.modData.LF_FarmReceiptId, jobId = "job:gone",
    actorId = actor.id, kind = "output", itemType = "Base.Tomato",
    destinationCategory = "food", phase = "recovery",
}
FarmWork.audit(F.base)
check(recoveredTomato.container == acceptedContainer and #rejectedContainer.items == 0
        and F.receipts[1].phase == "delivered",
    "farm output recovery skips a marked container with deposits disabled")

-- LF-28: successful sow consumption is terminal and cancellation must not try
-- to return the now-consumed exact seed.
fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant({ state = "plow", harvestable = false })
F.square(1, 1, plant)
tomatoSeed = seed(11001)
F.addStorage("storage:farm", "farming", { tomatoSeed })
sowJob = F.job("sow", 1, 1, {
    id = "job:cancel-consumed-sow", actorId = actor.id, cropType = "Tomato",
})
FarmWork.update(actor, {}, sowJob, {})
FarmWork.update(actor, {}, sowJob, {})
plant.state, plant.typeOfSeed = "seeded", "Tomato"
actor.inventory:Remove(tomatoSeed)
F.native[actor].active = false
cancelled, reason = FarmWork.cancelJob(sowJob.id, "cancel_after_sow")
check(cancelled == true and F.receipts[1].phase == "consumed"
        and F.receipts[1].blocker == nil,
    "cancelling after proven sow settles the consumed seed instead of reporting it missing")

-- LF-29: harvest authorization counts only usable seeds after both per-storage
-- reserve and protected receipt ownership.
fresh()
local reserveSeeds = { seed(12001), seed(12002), seed(12003) }
local reserveStorage = F.addStorage("storage:reserved-seeds", "farming", reserveSeeds)
reserveStorage.reserve = 2
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == 1 and complete == true,
    "seed availability subtracts the storage reserve from the complete census")
reserveSeeds[1].modData.LF_FarmReceiptId = "farm-receipt:protected-seed"
F.receipts[#F.receipts + 1] = {
    id = reserveSeeds[1].modData.LF_FarmReceiptId, jobId = "job:other",
    actorId = "other", kind = "borrowed", itemType = "Base.TomatoSeed", phase = "borrowed",
}
count, complete = FarmWork._seedCountForTests("Tomato")
check(count == 0 and complete == true,
    "protected committed seeds are excluded before the reserve is applied")

-- LF-34: a terminal night/threat return state belongs to one attempt only.
-- Dawn or Retry must create a fresh runtime phase instead of replaying the old
-- blocker forever.
fresh()
F.hour = 23
actor = F.actor("worker-a", 30, 1)
plant = F.plant()
F.square(31, 1, plant)
F.addStorage("storage:food", "food", {})
F.base.zones[#F.base.zones + 1] = {
    id = "zone:remote-farm", kind = "farm",
    x1 = 31, y1 = 1, x2 = 31, y2 = 1, z = 0,
}
harvest = F.job("harvest", 31, 1, {
    id = "job:night-retry", actorId = actor.id, cropType = "Tomato",
    zoneId = "zone:remote-farm",
})
handled, reason = FarmWork.update(actor, {}, harvest, {})
check(handled == false and reason == "farm_outside_night" and #F.nativeStarts == 0,
    "remote farm work blocks once at night")
F.hour = 9
handled, reason = FarmWork.update(actor, {}, harvest, {})
check(handled == true and reason == "farm_harvest_started" and #F.nativeStarts == 1,
    "the same farm job starts from a fresh phase after dawn")

fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant()
F.square(1, 1, plant)
F.addStorage("storage:food", "food", {})
harvest = F.job("harvest", 1, 1, {
    id = "job:threat-retry", actorId = actor.id, cropType = "Tomato",
})
handled, reason = FarmWork.update(actor, {}, harvest, {
    snapshot = { threats = { { distanceSq = 4 } } },
})
check(handled == false and reason == "unsafe_area" and #F.nativeStarts == 0,
    "a nearby threat blocks the current farm attempt")
handled, reason = FarmWork.update(actor, {}, harvest, { snapshot = { threats = {} } })
check(handled == true and reason == "farm_harvest_started" and #F.nativeStarts == 1,
    "Retry after the threat clears starts from a fresh phase")

-- LF-35/LF-39: receipt pressure may split one harvest across recovery passes.
-- Every output remains attributed, the job stays open until all are deposited,
-- and both checkpoint installation and removal invalidate a scheduled save.
fresh()
F.receiptLimit = 1
actor = F.actor("worker-a", 0, 1)
plant = F.plant()
F.square(1, 1, plant)
local cappedFoodStorage, cappedFoodContainer = F.addStorage("storage:food", "food", {})
harvest = F.job("harvest", 1, 1, {
    id = "job:capped-harvest", actorId = actor.id, cropType = "Tomato",
})
local revisionBefore = F.revision
handled, reason = FarmWork.update(actor, {}, harvest, {})
local revisionWithCheckpoint = F.revision
check(handled == true and reason == "farm_harvest_started"
        and revisionWithCheckpoint > revisionBefore
        and harvest.target.harvestStarted == true,
    "installing a harvest ownership checkpoint bumps save consistency")
local firstTomato = F.item("Base.Tomato", 13001, { category = "Food" })
local secondTomato = F.item("Base.Tomato", 13002, { category = "Food" })
actor.inventory:AddItem(firstTomato)
actor.inventory:AddItem(secondTomato)
plant.harvestable = false
F.native[actor].active = false
handled, reason = FarmWork.update(actor, {}, harvest, {})
check(handled == true and reason == "farm_harvest_receipt_wait"
        and F.completedJobs == 0 and #F.receipts == 1
        and firstTomato.modData.LF_FarmReceiptId ~= nil
        and secondTomato.modData.LF_FarmReceiptId == nil,
    "a full receipt ledger pauses after the accounted prefix without completing")
for _ = 1, 10 do
    FarmWork.update(actor, {}, harvest, {})
    if F.completedJobs > 0 then break end
end
check(F.completedJobs == 1 and #F.receipts == 2
        and #cappedFoodContainer.items == 2
        and firstTomato.modData.LF_FarmReceiptId == nil
        and secondTomato.modData.LF_FarmReceiptId == nil
        and harvest.target.harvestStarted == nil
        and F.revision > revisionWithCheckpoint,
    "partial receipt allocation resumes, deposits every output, then clears the checkpoint")

-- Abandoning the camp releases a farmer's obligations instead of waiting on
-- them: its action stops and the harvest it carries becomes its own, since no
-- camp storage remains to deliver it to.
fresh()
actor = F.actor("worker-a", 0, 1)
plant = F.plant()
local releaseSquare = F.square(1, 1, plant)
F.addStorage("storage:food", "food", {})
local releaseJob = F.job("harvest", 1, 1, {
    id = "job:release-harvest", actorId = actor.id, cropType = "Tomato",
})
FarmWork.update(actor, {}, releaseJob, {})
local carriedTomato = F.item("Base.Tomato", 32, { category = "Food" })
actor.inventory:AddItem(carriedTomato)
F.native[actor].active = false
releaseSquare.plant = nil
local released, releaseReason = FarmWork.releaseForAbandon("camp_abandoned")
check(released == true and F.native[actor] == nil
        and carriedTomato.modData.LF_FarmReceiptId == nil
        and FarmWork.canCancelActor(actor) == true,
    "abandoning the camp stops the farmer and leaves its carried harvest unmarked: "
        .. tostring(released) .. "/" .. tostring(releaseReason))

-- A receipt whose carrier no longer exists can never be returned. After a
-- grace period that rules out load ordering it is settled as lost, so it no
-- longer blocks its farm zone or the camp. An unloaded carrier never counts.
fresh()
local lostReceipt = { id = "farm-receipt:lost", jobId = "job:lost",
    actorId = "sc-gone-for-good", kind = "output", phase = "recovery" }
F.receipts[#F.receipts + 1] = lostReceipt
local lostAt = F.clock
local early = FarmWork._settleLostCarrierForTests(lostReceipt, lostAt)
local almost = FarmWork._settleLostCarrierForTests(lostReceipt, lostAt + 119000)
check(early == false and almost == false and lostReceipt.phase == "recovery"
        and FarmWork.canCancelJob("job:lost") == false,
    "a missing carrier's receipt is kept through the grace period")
local settledLost = FarmWork._settleLostCarrierForTests(lostReceipt, lostAt + 120000)
check(settledLost == true and lostReceipt.phase == "consumed"
        and lostReceipt.blocker == "carrier_lost"
        and FarmWork.canCancelJob("job:lost") == true,
    "after the grace period a missing carrier's receipt is settled as lost")
local away = F.actor("worker-away", 5, 5)
local awayReceipt = { id = "farm-receipt:away", jobId = "job:away",
    actorId = away.id, kind = "output", phase = "recovery" }
F.receipts[#F.receipts + 1] = awayReceipt
FarmWork._settleLostCarrierForTests(awayReceipt, lostAt)
check(FarmWork._settleLostCarrierForTests(awayReceipt, lostAt + 600000) == false
        and awayReceipt.phase == "recovery",
    "a carrier that is only out of reach keeps its receipt")

-- A farmer's carried can must not make a round trip through a shelf before
-- watering, and using it must not turn a personal tool into a camp loan.
fresh()
actor = F.actor("carried-farmer", 0, 1)
plant = F.plant({ waterLvl = 20, waterNeeded = 60, harvestable = false })
F.square(1, 1, plant)
local carriedCan = can(9901, 8)
actor.inventory:AddItem(carriedCan)
local originalResidents, originalDuty = SC.BaseLife.resident, SC.BaseLife.dutyResidentIds
SC.BaseLife.resident = function(id)
    return id == actor.id and { role = "farmer", duty = true } or nil
end
SC.BaseLife.dutyResidentIds = function() return { actor.id } end
local carriedQueued, carriedJob = FarmWork.audit(F.base)
check(carriedQueued == true and carriedJob.target.operation == "water"
        and carriedJob.assignedId == actor.id,
    "a carried full can admits dry plots and assigns its farmer")
handled, reason = FarmWork.update(actor, {}, carriedJob, {})
check(handled == true and reason == "farm_carried_water_ready" and #F.receipts == 0,
    "a carried can is reused without a fictitious camp loan")
check(FarmWork.isItemProtected(carriedCan, actor.id, "surplus_sort") == true,
    "an actively used carried can is reserved against shelving")
handled, reason = FarmWork.update(actor, {}, carriedJob, {})
check(handled == true and reason == "farm_water_started"
        and F.nativeStarts[#F.nativeStarts].intent.item == carriedCan,
    "the exact carried can is passed to the native water action")
plant.waterLvl = 70
F.native[actor].active = false
FarmWork.update(actor, {}, carriedJob, {})
FarmWork.update(actor, {}, carriedJob, {})
check(F.completedJobs == 1 and carriedCan.container == actor.inventory
        and #F.receipts == 0 and F.restoreCalls == 0
        and FarmWork.isItemProtected(carriedCan, actor.id, "surplus_sort") == false,
    "completion keeps the original tool and releases only its transient reservation")
SC.BaseLife.resident, SC.BaseLife.dutyResidentIds = originalResidents, originalDuty

fresh()
actor = F.actor("carried-cancel", 0, 1)
plant = F.plant({ waterLvl = 20, waterNeeded = 60, harvestable = false })
F.square(1, 1, plant)
carriedCan = can(9902, 8)
actor.inventory:AddItem(carriedCan)
carriedJob = F.job("water", 1, 1, { actorId = actor.id, uses = 2 })
FarmWork.update(actor, {}, carriedJob, {})
FarmWork.update(actor, {}, carriedJob, {})
check(FarmWork.cancelActor(actor, "player_order") == true
        and carriedCan.container == actor.inventory and #F.receipts == 0
        and FarmWork.isItemProtected(carriedCan, actor.id, "surplus_sort") == false,
    "cancelling native watering leaves a carried can with its original owner")
carriedCan.modData[FarmWork.ITEM_MARKER] = "farm-receipt:someone-else"
check(FarmWork.carriedWaterContainer(actor) == nil,
    "a carried can owned by another farm receipt is never adopted")

fresh()
actor = F.actor("carried-missing", 0, 1)
plant = F.plant({ waterLvl = 20, waterNeeded = 60, harvestable = false })
F.square(1, 1, plant)
carriedCan = can(9903, 8)
actor.inventory:AddItem(carriedCan)
carriedJob = F.job("water", 1, 1, { actorId = actor.id, uses = 2 })
FarmWork.update(actor, {}, carriedJob, {})
actor.inventory:Remove(carriedCan)
check(FarmWork.isItemProtected(carriedCan, actor.id, "surplus_sort") == false,
    "losing the exact carried item releases its transient protection")
handled, reason = FarmWork.update(actor, {}, carriedJob, {})
check(handled == false and reason == "farm_supply_missing" and #F.receipts == 0
        and #actor.inventory.items == 0,
    "a missing carried tool is never recreated or converted into a storage loan")

-- A job named for the can's carrier must not outlast that farmer's ability to
-- do it. Nobody else may claim a named job and the plot cannot queue another.
for _, case in ipairs({
    { name = "stays", keeps = true, change = function() end },
    { name = "leaves duty", change = function(_, resident) resident.duty = false end },
    { name = "changes role", change = function(_, resident) resident.role = "guard" end },
    { name = "leaves camp", change = function(farmer) farmer.x = 200 end },
    { name = "dies but remains registered", keeps = true, change = function(farmer) function farmer:isDead() return true end end },
    { name = "loses the can", change = function(farmer, _, item) farmer.inventory:Remove(item) end },
    { name = "is gone from the registry", change = function(farmer) F.actors[farmer.id] = nil end },
}) do
    fresh()
    actor = F.actor("carried-" .. case.name, 0, 1)
    plant = F.plant({ waterLvl = 20, waterNeeded = 60, harvestable = false })
    F.square(1, 1, plant)
    carriedCan = can(9910, 8)
    actor.inventory:AddItem(carriedCan)
    local resident = { role = "farmer", duty = true }
    originalResidents, originalDuty = SC.BaseLife.resident, SC.BaseLife.dutyResidentIds
    SC.BaseLife.resident = function(id) return id == actor.id and resident or nil end
    SC.BaseLife.dutyResidentIds = function() return { actor.id } end
    carriedQueued, carriedJob = FarmWork.audit(F.base)
    check(carriedQueued == true and carriedJob.assignedId == actor.id,
        "the fixture starts with a job named for the carrier: " .. case.name)
    case.change(actor, resident, carriedCan)
    FarmWork.audit(F.base)
    if case.keeps then
        check(carriedJob.assignedId == actor.id, "a farmer who can still do it keeps the named job")
    else
        check(carriedJob.assignedId == nil, "the named water job reopens when its farmer " .. case.name)
    end
    SC.BaseLife.resident, SC.BaseLife.dutyResidentIds = originalResidents, originalDuty
end

fresh()
actor=F.actor("handoff-farmer",0,1)
F.square(1,1,F.plant({waterLvl=10,waterNeeded=60}))
local oldCan=can(990,2)
local _,oldSource=F.addStorage("storage:handoff","farming",{oldCan})
local oldJob=F.job("water",1,1,{id="job:old-water",actorId=actor.id,uses=1})
check(FarmWork.update(actor,{},oldJob,{}),"handoff fixture borrows its original can")
local restore=SC.BaseWork.restoreToStorage
SC.BaseWork.restoreToStorage=function() return false,"storage_out_of_reach" end
F.returnMode="pending"
local nextJob=F.job("water",1,1,{id="job:new-water",actorId=actor.id,uses=1})
handled,reason=FarmWork.update(actor,{},nextJob,{})
check(handled and reason=="base_storage_looting" and #F.receipts==1 and oldCan.container==actor.inventory,
    "a new job retains the old loan while its native return is pending")
F.returnMode="complete"
FarmWork.update(actor,{},nextJob,{})
check(oldCan.container==oldSource and F.receipts[1].phase=="returned","handoff returns the exact old can before taking another")
SC.BaseWork.restoreToStorage=restore
FarmWork.update(actor,{},nextJob,{})
FarmWork.update(actor,{},nextJob,{})
check(F.receipts[2] and F.receipts[2].jobId==nextJob.id,"the next job only borrows after previous ownership settles")
fresh()
actor=F.actor("watering-tools",0,1)
local emptyBucket=F.item("Base.Bucket",9990,{fluidAmount=0,fluidCapacity=10})
local preparedCan=can(9992,5)
F.addStorage("storage:mixed-tools","farming",{emptyBucket,preparedCan})
local wateringJob=F.job("water",1,1,{id="job:tool-choice",actorId=actor.id,uses=1})
F.square(1,1,F.plant({waterLvl=10,waterNeeded=60,harvestable=false}))
FarmWork.update(actor,{},wateringJob,{})
check(preparedCan.container==actor.inventory and emptyBucket.container~=actor.inventory,
    "watering reuses a prepared can instead of appropriating the first empty milk bucket")
fresh()
actor=F.actor("mixed-farmer",0,1)
actor.inventory:AddItem(can(9991,8))
F.square(1,1,F.plant({waterLvl=10,waterNeeded=60,harvestable=false}))
local oldAnimal,oldResidents,oldDuty=SC.AnimalWork,SC.BaseLife.resident,SC.BaseLife.dutyResidentIds
SC.BaseLife.resident=function(id) return {role="farmer",duty=true} end
SC.BaseLife.dutyResidentIds=function() return {actor.id} end
SC.AnimalWork={candidate=function() return nil,"animal_audit_pending",true end}
local mixedQueued,mixedJob,mixedPending=FarmWork.audit(F.base)
check(mixedQueued and mixedJob.target.operation=="water" and mixedPending==true,
    "a crop is offered while animal discovery continues, without losing its continuation")
SC.AnimalWork,SC.BaseLife.resident,SC.BaseLife.dutyResidentIds=oldAnimal,oldResidents,oldDuty
-- A cold harvest can have no ledger yet, while its saved native baseline
-- still needs the original farmer. Both cancellation checks keep it intact.
fresh()
local dormantHarvest = F.job("harvest", 1, 1, {id = "job:dormant-harvest", actorId = "missing-worker"})
dormantHarvest.target.harvestStarted = true
dormantHarvest.target.harvestActorId = "missing-worker"
dormantHarvest.target.harvestBeforeStableIds = "|crop:71|"
local cancellable, checkpointReason = FarmWork.canCancelJob(dormantHarvest.id)
check(cancellable == false and checkpointReason == "farm_recovery_pending"
    and #F.receipts == 0, "cold native harvest prevents cancelling its saved checkpoint")
cancellable, checkpointReason = FarmWork.cancelJob(dormantHarvest.id)
check(cancellable == false and checkpointReason == "farm_recovery_pending"
    and dormantHarvest.target.harvestBeforeStableIds == "|crop:71|",
    "direct cancellation preserves the same native baseline until its owner can reconcile")
print("FARMING_LIFECYCLE_PASS checks=" .. tostring(checks))
