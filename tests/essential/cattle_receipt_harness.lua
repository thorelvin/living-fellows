-- SPDX-License-Identifier: MIT
-- Exercise the real save normalizer before the native-shaped farm fixture.
local SC=LivingFellows
local B=SC.BaseLife
local function check(okay,message) assert(okay,"milk persistence: "..message) end
B.reset()
check(B.create({x=10,y=10,z=0},"Milk receipts"),"camp fixture creates")
local f=SC.TestFixture
local _,owner=f.containerObject(f.makeSquare(10,10,0),{})
function owner:getObjectIndex() return 0 end
local storageOkay,storage=B.registerStorage(owner,"farming")
check(storageOkay,"real source storage registers")
local okay,receipt=B.allocateFarmReceipt({jobId="job:1",actorId="farmer",kind="borrowed",
    itemType="Base.Bucket",nativeId="101",sourceStorageId=storage.id,
    milk={version=1,cowId=42,zoneId="10",day=4,fluid="CowMilk",before=0,after=1.7,litres=1.7,lost=0,
        urgent=true,staged=true,destinationStorageId=storage.id}})
check(okay,"exact borrowed milk receipt allocates")
check(SC.FarmWork.pendingMilkInventory("farmer") and not SC.FarmWork.pendingMilkInventory("another-farmer"),
    "only the outstanding milk receipt owner requests exact native-ID inventory persistence")
check(not B.updateFarmReceipt(receipt.id,{phase="delivered",milk={version=99}})
    and receipt.phase=="borrowed","invalid milk metadata cannot partially settle a receipt")
check(B.updateFarmReceipt(receipt.id,{kind="output",phase="carried",destinationCategory="fresh_food"}),
    "milk loan changes purpose without changing its identity")
local saved=B.export()
check(B.restore(saved),"real farm document reloads")
check(SC.FarmWork.pendingMilkInventory("farmer"),"reload retains the exact-inventory requirement until delivery")
check(B.updateFarmReceipt(receipt.id,{phase="delivered"}) and not SC.FarmWork.pendingMilkInventory("farmer"),
    "verified delivery returns the actor to ordinary inventory persistence")
B.updateFarmReceipt(receipt.id,{phase="carried"})
local restored=B.farmReceipt(receipt.id)
check(restored.nativeId=="101" and restored.sourceStorageId==storage.id
    and restored.kind=="output" and restored.milk.cowId==42 and restored.milk.after==1.7
    and restored.milk.litres==1.7 and restored.milk.day==4 and restored.milk.urgent
    and restored.milk.staged and restored.milk.destinationStorageId==storage.id,
    "reload retains owner, source, destination, staging and measured volumes")
B.animalDocument().zones["10"]={milked={["42"]={day=4,jobId="job:1"}}}
check(B.restore(B.export()) and B.animalDocument().zones["10"].milked["42"].day==4,
    "daily evidence survives in the existing animal schema")
B.animalDocument().zones["10"].milked={}
SC.AnimalWork.recoverReceipt(B.farmReceipt(receipt.id))
check(B.animalDocument().zones["10"].milked["42"].day==4,
    "a verified partial-load receipt rebuilds missing daily evidence without replaying milk")
local malformed=B.export()
malformed.bases[malformed.activeBaseId].farm.receipts[1].milk.version=99
check(B.restore(malformed) and B.farmReceipt(receipt.id).milkInvalid
    and B.farmReceipt(receipt.id).phase=="quarantined","unknown milk evidence preserves the save and fails closed")
B.reset() B.create({x=10,y=10,z=0},"Urgent welfare")
local worker=f.actor("milk-farmer",10,10)
worker.modData.SC_Order="base_duty"
f.registry["milk-farmer"]={id="milk-farmer",actor=worker,recruited=true}
B.assign("milk-farmer","farmer",true)
local oldCattle = SC.Config._setForTests("animalCattleEnabled", 1)
local oldMilk = SC.Config._setForTests("animalMilkEnabled", 1)
B.enqueueJob({type="farm",priority=5,target={animal=true,cattle=true,operation="animal_water",x=10,y=10,z=0}})
local queued,milkJob=B.enqueueJob({type="farm",priority=6,target={animal=true,cattle=true,
    operation="animal_milk",urgent=true,cowId=42,nativeZoneId="10",x=11,y=10,z=0}})
check(queued and milkJob.priority==5,"milking respects the existing job priority range")
check(B.priorityWorkFor("milk-farmer")==milkJob,"unassigned urgent milking interrupts optional camp activity")
local oldPriority,oldAssignment=milkJob.priority,milkJob.assignedId
milkJob.priority,milkJob.assignedId=1,"milk-farmer"
check(B.priorityWorkFor("milk-farmer")==milkJob,"assigned farm work retains priority through optional scavenging searches")
milkJob.priority,milkJob.assignedId=oldPriority,oldAssignment
local allocated,returnedLoan=B.allocateFarmReceipt({jobId=milkJob.id,actorId="milk-farmer",kind="borrowed",
    itemType="Base.Bucket",nativeId="202",sourceStorageId=storage.id})
check(allocated,"interrupted milking has an exact bucket loan")
milkJob.target.milkReceiptId=returnedLoan.id
B.updateFarmReceipt(returnedLoan.id,{phase="returned"})
B.allocateFarmReceipt({jobId="job:other-farm",actorId="another-farmer",kind="borrowed",
    itemType="Base.Bucket",nativeId="203",sourceStorageId=storage.id})
check(milkJob.target.milkReceiptId==nil and B.farmReceipt(returnedLoan.id)==nil,
    "compacting a verified returned bucket clears its retry pointer without recreating cargo")
check(B.claimJob("milk-farmer")==milkJob,"urgent milking scores above the nearer water job")
B.releaseJob(milkJob.id,"milk-farmer","fixture")
B.cancelJob(milkJob.id)
local _,nextMilk=B.enqueueJob({type="farm",priority=5,target={animal=true,cattle=true,
    operation="animal_milk",urgent=true,cowId=43,nativeZoneId="10",x=11,y=10,z=0}})
local S=SC.ActionSupervisor
local token=S.begin(worker,{owner="downtime",action="gear_check",priority=10,
    interruptible=true,metadata={commandSerial=0}})
local peek,cancel,update,work=SC.Downtime.peek,SC.Downtime.cancel,SC.Downtime.update,SC.FarmWork.update
SC.Downtime.peek=function() return {active={kind="gear_check"}} end
SC.Downtime.cancel=function() S.complete(token,"released") return true end
SC.Downtime.update=function() return true,"optional_activity" end
SC.FarmWork.update=function() return true,"milk_work" end
local decision={}
check(B.priorityWorkFor("milk-farmer")==nextMilk and SC.AnimalWork.urgentMilkJob(nextMilk),
    "fresh urgent work remains eligible: priority="..tostring(B.priorityWorkFor("milk-farmer") and B.priorityWorkFor("milk-farmer").id)
        .." milk="..tostring(SC.AnimalWork.urgentMilkJob(nextMilk)))
SC.Decision._holdOwnedActivityOrPacingForTests(worker,f.player,
    {threatCount=0,immediateCount=0,threats={}},{health=100,alive=true,bleedingCount=0},{},
    {order="base_duty",recruited=true,commandSerial=0},decision,f.clock+2000,{})
SC.Decision._holdOwnedActivityOrPacingForTests(worker,f.player,
    {threatCount=0,immediateCount=0,threats={}},{health=100,alive=true,bleedingCount=0},{},
    {order="base_duty",recruited=true,commandSerial=0},decision,f.clock+3001,{})
check(B.jobFor("milk-farmer")==nextMilk and decision.current=="base_work" and S.current(worker)==nil,
    "urgent milk releases optional activity: job="..tostring(B.jobFor("milk-farmer") and B.jobFor("milk-farmer").id)
        .." expected="..nextMilk.id.." decision="..tostring(decision.current).." intent="..tostring(decision.intent)
        .." owner="..tostring(S.current(worker) and S.current(worker).owner))
SC.Downtime.peek,SC.Downtime.cancel,SC.Downtime.update,SC.FarmWork.update=peek,cancel,update,work
local cowMilk=Fluid.CowMilk
Fluid.CowMilk={name="CowMilk"}
local milkBottle=f.item("Base.WaterBottle","Drainable")
local milkFluid={amount=2}
function milkFluid:getAmount() return self.amount end
function milkFluid:isPureFluid(kind) return self.amount>0 and kind==Fluid.CowMilk end
function milkBottle:getFluidContainer() return milkFluid end
check(SC.Logistics.itemCategory(milkBottle)=="food" and B.foodStorageCategory(milkBottle)=="fresh_food",
    "native numeric fluid readings classify a milk-filled water bottle as fresh food without tonumber varargs")
milkFluid.amount=0
check(SC.Logistics.itemCategory(milkBottle)~="food","an emptied milk bottle loses its food classification")
Fluid.CowMilk=cowMilk
SC.Config._setForTests("animalCattleEnabled", oldCattle)
SC.Config._setForTests("animalMilkEnabled", oldMilk)

-- Leaving the Farmer role settles animal jobs without losing the exact
-- supplies or output an owner still has to put away.
do
    local workerId, successorId = "milk-farmer", "milk-successor"
    local function newCamp()
        B.reset()
        check(B.create({ x = 10, y = 10, z = 0 }, "Farmer role loss"), "role loss camp creates")
        local successor = f.actor(successorId, 10, 10)
        f.registry[successorId] = { id = successorId, actor = successor, recruited = true }
        check(B.assign(workerId, "farmer", true), "farmer goes on duty")
        check(B.assign(successorId, "farmer", true), "successor goes on duty")
        return successor
    end
    local function animalJob(assignedId)
        local accepted, job = B.enqueueJob({ type = "farm", assignedId = assignedId,
            target = { animal = true, cattle = true, operation = "animal_milk",
                cowId = 42, nativeZoneId = "10", x = 10, y = 10, z = 0 } })
        check(accepted, "animal job queues")
        return job
    end

    newCamp()
    local idle = animalJob(workerId)
    check(B.assign(workerId, "generalist", true) and not B.job(idle.id)
        and B.resident(workerId).role == "generalist",
        "role loss cancels an idle animal job assigned solely to that farmer")
    check(B.assign(workerId, "farmer", true), "farmer returns before the lease test")
    local leased = animalJob()
    check(B.claimJob(workerId) == leased and B.touchJob(leased.id, workerId, "active"),
        "farmer owns only the animal job lease")
    check(B.assign(workerId, "generalist", true) and B.job(leased.id) == leased
        and leased.reservedBy == nil and leased.assignedId == nil and leased.state == "pending"
        and B.resident(workerId).role == "generalist" and B.claimJob(successorId) == leased,
        "a role change releases a clean animal lease for the next farmer")

    newCamp()
    local cropOkay, crop = B.enqueueJob({ type = "farm", assignedId = workerId,
        target = { operation = "water", x = 10, y = 10, z = 0 } })
    check(cropOkay and B.claimJob(workerId) == crop and B.touchJob(crop.id, workerId, "active"),
        "worker can hold ordinary crop work")
    check(B.assign(workerId, "generalist", true) and B.job(crop.id) == crop
        and crop.assignedId == workerId and crop.reservedBy == workerId
        and B.resident(workerId).role == "generalist"
        and select(2, SC.FarmWork.jobModifier(workerId, crop, B.resident(workerId), f.registry[workerId])) == true,
        "changing roles keeps eligible crop work")

    for _, kind in ipairs({ "borrowed", "output" }) do
        newCamp()
        local assigned = kind == "borrowed"
        local job = animalJob(assigned and workerId or nil)
        check(B.claimJob(workerId) == job and B.touchJob(job.id, workerId, "active"),
            "farmer claims the animal job before borrowing or milking")
        local box, source = f.containerObject(f.makeSquare(10, 10, 0), {})
        function source:getObjectIndex() return 0 end
        local registered, row = B.registerStorage(source, "farming")
        check(registered, "the original farm supply shelf is marked")
        local bucket = f.item("Base.Bucket", "Drainable")
        function bucket:getID() return 702 end
        worker:getInventory():AddItem(bucket)
        local allocated, owned = B.allocateFarmReceipt({ jobId = job.id, actorId = workerId,
            kind = kind, phase = assigned and "borrowed" or "carried",
            nativeId = tostring(bucket:getID()), itemType = "Base.Bucket", sourceStorageId = row.id,
            milk = not assigned and { version = 1, cowId = 42, zoneId = "10",
                day = 4, fluid = "CowMilk", before = 0, after = 1.7, litres = 1.7 } or nil })
        check(allocated, "the exact farm bucket receipt exists")
        bucket:getModData().LF_FarmReceiptId = owned.id
        job.target.milkReceiptId = owned.id
        if assigned then
            check(B.blockJob(job.id, workerId, "base_storage_unloaded"), "blocked loan keeps the worker's receipt")
        end

        local changed, why
        if assigned then
            changed, why = B.setDuty(workerId, false)
        else
            changed, why = B.assign(workerId, "generalist", true)
        end
        check(changed == false and why == "farm_recovery_pending"
            and B.resident(workerId).role == "farmer" and B.resident(workerId).duty == true
            and B.job(job.id) == job and job.target.milkReceiptId == owned.id
            and (assigned and job.state == "blocked" and job.assignedId == workerId
                or not assigned and job.state == "active" and job.reservedBy == workerId)
            and B.farmReceipt(owned.id) == owned and owned.nativeId == "702"
            and worker:getInventory():contains(bucket) and not box:contains(bucket)
            and bucket:getModData().LF_FarmReceiptId == owned.id,
            "unfinished animal cargo keeps its exact receipt and farmer after refused role loss")
        worker:getInventory():Remove(bucket)
    end

    local function attachBucketLoan(actor, actorId, job)
        local square = f.makeSquare(10, 10, 0)
        local _, source = f.containerObject(square, {})
        function source:getObjectIndex() return 0 end
        local registered, row = B.registerStorage(source, "farming")
        check(registered, "group fixture marks the original farm shelf")
        local bucket = f.item("Base.Bucket", "Drainable")
        function bucket:getID() return 703 end
        actor:getInventory():AddItem(bucket)
        local allocated, receipt = B.allocateFarmReceipt({ jobId = job.id, actorId = actorId,
            kind = "borrowed", phase = "borrowed", nativeId = "703",
            itemType = "Base.Bucket", sourceStorageId = row.id })
        check(allocated, "the later animal job owns the exact bucket")
        bucket:getModData().LF_FarmReceiptId = receipt.id
        job.target.milkReceiptId = receipt.id
        return bucket, receipt
    end

    for _, leaseOnly in ipairs({ false, true }) do
        local successor = newCamp()
        local first = animalJob(not leaseOnly and workerId or nil)
        if leaseOnly then
            check(B.claimJob(workerId) == first and B.touchJob(first.id, workerId, "active"),
                "the first farmer has a clean active lease")
        end
        local later = animalJob(successorId)
        local bucket, receipt = attachBucketLoan(successor, successorId, later)
        local commands, squad = SC.Commands, "Farm preflight"
        for _, actor in ipairs({ worker, successor }) do
            local md = actor:getModData()
            md.SC_Recruited, md.SC_Order, md.SC_Group = true, "base_duty", squad
            local command = commands.peek(actor)
            command.recruited, command.order, command.group = true, "base_duty", squad
        end
        local changed, why, results = commands.issue(workerId, "follow",
            { scope = "group", group = squad }, f.player)
        check(changed == false and B.job(first.id) == first
            and (leaseOnly and first.reservedBy == workerId or first.assignedId == workerId)
            and B.job(later.id) == later and later.assignedId == successorId
            and B.resident(workerId).duty and B.resident(successorId).duty
            and commands.peek(worker).order == "base_duty" and commands.peek(successor).order == "base_duty"
            and B.farmReceipt(receipt.id) == receipt and successor:getInventory():contains(bucket)
            and bucket:getModData().LF_FarmReceiptId == receipt.id,
            "a later farmer's exact loan leaves the earlier animal assignment or lease intact: " .. tostring(why))
        check(why == "group_prevalidation:farm_recovery_pending" and results[2].id == successorId
            and results[2].ok == false and results[2].reason == "farm_recovery_pending",
            "group preflight identifies the farmer whose recovery is pending")
        successor:getInventory():Remove(bucket)
        bucket:getModData().LF_FarmReceiptId = nil
        check(B.updateFarmReceipt(receipt.id, { phase = "returned" }),
            "the exact loan settles before ordering the squad again")
        changed, why = commands.issue(workerId, "follow", { scope = "group", group = squad }, f.player)
        check(changed == true and commands.peek(worker).order == "follow"
            and commands.peek(successor).order == "follow" and B.job(later.id) == nil
            and (leaseOnly and B.job(first.id) == first and first.reservedBy == nil
                or not leaseOnly and B.job(first.id) == nil),
            "group Follow settles both farmers' jobs after the loan returns: " .. tostring(why))
    end

    newCamp()
    local earlier, later = animalJob(workerId), animalJob(workerId)
    local bucket, receipt = attachBucketLoan(worker, workerId, later)
    local changed, why = B.assign(workerId, "generalist", true)
    check(changed == false and why == "farm_recovery_pending" and B.job(earlier.id) == earlier
        and B.job(later.id) == later and B.farmReceipt(receipt.id) == receipt
        and B.resident(workerId).role == "farmer",
        "a mixed role change checks every assigned animal job before cancelling any")
    worker:getInventory():Remove(bucket)
end

-- Species and native floor-output extensions use the same real normalizer.
B.reset() B.create({x=10,y=10,z=0},"Sheep receipts")
local sheepOkay,sheepReceipt=B.allocateFarmReceipt({jobId="job:1",actorId="shepherd",kind="output",
    itemType="Base.Bucket",nativeId="201",phase="carried",destinationCategory="fresh_food",
    milk={version=1,cowId=202,zoneId="10",day=4,fluid="SheepMilk",before=0,after=1.5,litres=1.5,lost=0}})
check(sheepOkay and sheepReceipt.milk.species=="sheep","legacy animal ID supports verified sheep milk")
sheepReceipt.milk.poured=0
sheepReceipt.milk.pour={storageId="storage:99",source=1.5,target=0.5}
check(B.updateFarmReceipt(sheepReceipt.id,{milk=sheepReceipt.milk}) and B.restore(B.export()),
    "optional native-pour checkpoint survives the real save normalizer")
sheepReceipt=B.farmReceipt(sheepReceipt.id)
check(sheepReceipt.milk.poured==0 and sheepReceipt.milk.pour.source==1.5
    and sheepReceipt.milk.pour.target==0.5 and sheepReceipt.milk.pour.storageId=="storage:99",
    "reload retains the exact receiver and both measured quantities")
local woolOkay,woolReceipt=B.allocateFarmReceipt({jobId="job:2",actorId="shepherd",kind="output",
    itemType="Base.WoolRaw",nativeId="301",phase="selected",destinationCategory="crafting",
    wool={version=1,animalId=202,x=11,y=12,z=0,before=16,after=15}})
check(woolOkay and woolReceipt.wool.animalId==202,"exact native floor wool receipt allocates")
check(SC.FarmWork.pendingMilkInventory("shepherd") and not SC.FarmWork.pendingMilkInventory("other"),
    "pending sheep outputs enable exact native-ID saving only for their owner")
check(B.restore(B.export()),"cow-compatible farm schema reloads sheep outputs")
check(B.farmReceipt(woolReceipt.id).wool.x==11 and B.farmReceipt(woolReceipt.id).nativeId=="301"
    and B.farmReceipt(sheepReceipt.id).milk.fluid=="SheepMilk","reload retains floor identity and distinct sheep milk")
check(not B.updateFarmReceipt(woolReceipt.id,{phase="delivered",wool={version=99}})
    and B.farmReceipt(woolReceipt.id).phase=="selected","invalid wool update cannot partially settle output")
check(not B.updateFarmReceipt(woolReceipt.id,{phase="delivered",wool={version=1,animalId=202,x=11,y=12,z=0,before=16,after=16}})
    and B.farmReceipt(woolReceipt.id).phase=="selected","wool evidence must contain an actual native unit debit")
local damaged=B.export()
damaged.bases[damaged.activeBaseId].farm.receipts[2].wool.version=99
check(B.restore(damaged) and B.farmReceipt(woolReceipt.id).woolInvalid
    and B.farmReceipt(woolReceipt.id).phase=="quarantined","unsupported wool evidence quarantines without fabrication")
B.reset()
print("CATTLE_RECEIPT_PASS")
