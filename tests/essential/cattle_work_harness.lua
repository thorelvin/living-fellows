-- SPDX-License-Identifier: MIT
local SC,F=LivingFellows,FarmLifecycleFixture
local A,U=SC.AnimalWork,SC.GameplayUtil
local checks=0
local function check(okay,message) checks=checks+1 assert(okay,"cattle: "..message) end
local oldCattle = SC.Config._setForTests("animalCattleEnabled", 1)
local oldClose = SC.Config._setForTests("animalCloseEnabled", 1)
ArrayList={new=function()
    local list={rows={}}
    function list:addAll(values) for _,item in ipairs(values) do self.rows[#self.rows+1]=item end end
    function list:size() return #self.rows end
    function list:get(index) return self.rows[index+1] end
    return list
end}
getGameTime=function() return {getWorldAgeHours=function() return 100 end,
    getTimeOfDay=function() return F.hour end} end
local function animal(id,kind,baby,female)
    return {x=4,y=4,z=0,stress=0,getAnimalID=function() return id end,getAnimalType=function() return kind end,
        getModData=function() return {} end,getHealth=function() return 1 end,
        isBaby=function() return baby==true end,getCustomName=function() return "" end,
        isHeld=function() return false end,getAge=function() return baby and 10 or 500 end,
        getData=function() return {isFemale=function() return female==true end} end,
        getStress=function(self) return self.stress end,isAnimalAttacking=function(self) return self.attacking==true end,
        canBePutInHutch=function() return kind=="hen" end}
end
local function fresh(animals,width,height)
    SC.FarmWork.reset() F.reset() SC.Performance=nil
    F.base.zones[1].x2,F.base.zones[1].y2=40,40
    F.base.farm.animals={version=1,zones={}}
    SC.BaseLife.animalDocument=function() return F.base.farm.animals end
    local zone={animals=animals,w=width or 2,h=height or 1,hutches={},troughs={}}
    function zone:getId() return 42 end
    function zone:getX() return 2 end function zone:getY() return 2 end function zone:getZ() return 0 end
    function zone:getW() return self.w end function zone:getH() return self.h end
    function zone:getFullZoneSize() return self.w*self.h end
    function zone:isFullyStreamed() return true end
    function zone:getHutchs() return self.hutches end function zone:getTroughs() return self.troughs end
    function zone:getAnimalsInZone()
        self.animals.size=function(rows) return #rows end return self.animals
    end
    DesignationZoneAnimal={getAllZones=function() return {zone} end}
    for x=2,zone.w+1 do for y=2,zone.h+1 do
        local square=F.square(x,y)
        function square:getAnimals() return x==2 and y==2 and zone.animals or {} end
    end end
    for index=1,2 do
        local trough={x=index+1,y=2,z=0,water=0,feed=0,container=F.container()}
        trough.square=F.squares[tostring(index+1)..":2:0"]
        function trough:getWater() return self.water end function trough:getMaxWater() return 100 end
        function trough:getCurrentFeedAmount() return self.feed end function trough:getMaxFeed() return 100 end
        function trough:getContainer() return self.container end function trough:getSquare() return self.square end
        function trough:getObjectIndex() return 0 end
        zone.troughs[index]=trough
    end
    return zone
end
local hen,cow,bull,calf=animal(1,"hen",false,true),animal(2,"cow",false,true),
    animal(3,"bull",false,false),animal(4,"cowcalf",true,false)
local zone=fresh({hen,cow,bull,calf})
check(A.candidate(F.base).operation=="animal_water","mixed pen retains shared care")
local saved=F.base.farm.animals.zones["42"]
check(saved.census.chicken.hens==1 and saved.census.cattle.cows==1
    and saved.census.cattle.bulls==1 and saved.census.cattle.calves==1,"species have separate complete counts")
check(#saved.flockIds==1 and saved.flockIds[1]==1,"cattle never enter retained chicken identities")
check(saved.minimumEnclosureTiles==80,"native enclosure minimum is not multiplied by herd count")
zone=fresh({cow}) cow.x,cow.y=2.5,2.5
for _,square in pairs(F.squares) do function square:getAnimals() return {} end end
check(A.candidate(F.base).operation=="animal_water"
    and F.base.farm.animals.zones["42"].census.cattle.cows==1,
    "native zone membership recovers a moving cow missed by the tile frontier")
cow.x,cow.y=4,4
zone=fresh({cow})
A.candidate(F.base)
check(F.base.farm.animals.zones["42"].blocker=="animal_cattle_enclosure_small",
    "small cattle pasture reports informational space without requiring a hutch")
zone=fresh({hen,animal(5,"sheep",false,true)})
check(A.candidate(F.base).operation=="animal_water","unsupported species does not suppress supported care")
check(F.base.farm.animals.zones["42"].census.unsupported,"unsupported species remains incomplete for irreversible policy")
check(not A.breedingPlan({complete=true,capacity=20,unsupported=true},
    {verified=true,stock=100,dailyPerBird=1}).verified,"unsupported population cannot authorize breeding")

zone=fresh({cow},32,32)
local originalGrid,reads=U.gridSquare,0
U.gridSquare=function(...) reads=reads+1 return originalGrid(...) end
local candidate,reason,pending=A.candidate(F.base,2)
check(candidate==nil and pending and reads<=2,"large pasture yields within requested square slice")
for _=1,600 do
    local before=reads candidate,reason,pending=A.candidate(F.base,2)
    check(reads-before<=2,"continuations retain the same square budget")
    if candidate then break end
end
U.gridSquare=originalGrid
check(candidate and candidate.operation=="animal_water","1024-tile cattle pasture finishes across bounded slices")
zone=fresh({hen},32,32)
for _=1,70 do candidate=A.candidate(F.base,16) end
check(candidate==nil and F.base.farm.animals.zones["42"]==nil,"large chicken-only pen cannot gain cattle permission")
SC.Config._setForTests("animalCattleEnabled", 0)
zone=fresh({cow})
check(A.candidate(F.base)==nil,"disabled cattle cannot admit work")
SC.Config._setForTests("animalCattleEnabled", 1)
zone=fresh({hen,cow})
zone.troughs[1].water,zone.troughs[2].feed=100,100
local hutch={x=2,y=2,z=0,occupants={hen},square=F.squares["2:2:0"]}
function hutch:getHutch() return "hutchhen" end function hutch:getSquare() return self.square end
function hutch:getObjectIndex() return 0 end function hutch:getMaxAnimals() return 8 end
function hutch:getMaxNestBox() return 0 end function hutch:getAnimalInNestBox() return nil end
function hutch:isDoorClosed() return false end
function hutch:getAnimalInside() return {size=function() return #self.occupants end,
    values=function() return self.occupants end} end
zone.hutches={{getHutch=function() return hutch end}}
F.hour=22
candidate=A.candidate(F.base)
check(candidate and candidate.operation=="animal_close","registered cattle cannot block sheltered chickens closing")
hutch.occupants={} F.clock=F.clock+1000
check(A.candidate(F.base)==nil,"mixed pen still keeps a missing chicken's door open")

zone=fresh({cow})
zone.troughs[1].water=100
candidate=A.candidate(F.base)
local farmer=F.actor("farmer",2,2)
local feedJob=F.job("animal_feed",3,2,candidate)
local apple=F.item("Base.Apple",201)
function apple:getAnimalFeedType() return "Fruits" end
function apple:getHungerChange() return -.12 end
F.addStorage("storage:farming","farming",{apple})
local handled,why=SC.FarmWork.update(farmer,{},feedJob,{})
check(handled==false and why=="farm_supply_missing","cattle care does not donate human fruit even from farming storage")
local feed=F.item("Base.AnimalFeedBag",202)
function feed:getAnimalFeedType() return "AnimalFeed" end
function feed:getCurrentUses() return 20 end
local source,sourceContainer=F.addStorage("storage:cattle-feed","farming",{feed})
handled,why=SC.FarmWork.update(farmer,{},feedJob,{})
check(handled and feed:getContainer()==farmer.inventory and SC.FarmWork.isItemProtected(feed),
    "cattle feed uses the exact protected borrowing receipt")
local seeds=F.item("Base.SunflowerSeeds",203)
function seeds:getAnimalFeedType() return "Seeds" end
check(A.isFeed(seeds,"chicken") and not A.isFeed(seeds,"cattle"),"chicken-only feed is not offered to cattle")

zone=fresh({cow})
candidate=A.candidate(F.base)
zone.troughs[1].water=30
local waterJob=F.job("animal_water",2,2,candidate)
waterJob.target.waterTrips=2
F.base.farm.animals.zones["42"].refills={[waterJob.target.deviceKey]=true}
farmer=F.actor("farmer",2,2)
local state={jobId=waterJob.id}
handled,why=A.update(farmer,{},waterJob,{},state)
check(handled and state.animalReturn,"two donor trips yield the cattle water job with cargo intact")
A.update(farmer,{},waterJob,{},state)
check(waterJob.state=="completed","yielded water work closes its existing job")
candidate=A.candidate(F.base)
check(candidate and candidate.operation=="animal_feed","empty feed outranks topping up a safely supplied trough")
zone.troughs[2].feed=50
candidate=A.candidate(F.base)
check(candidate and candidate.operation=="animal_water" and candidate.high==90,
    "routine top-up resumes with the original high-water target after urgent feed is supplied")
zone.troughs[1].water=90
zone.troughs[2].feed=0
candidate=A.candidate(F.base)
check(candidate and candidate.operation=="animal_feed","reaching high water clears its continuation")
local risk={cattle={animals={{id=3,kind="bull"}}},members={[3]=bull}}
check(not A.cattleThreat(farmer,risk),"a calm nearby bull does not invent danger")
bull.stress=70
check(A.cattleThreat(farmer,risk),"a stressed nearby bull blocks cattle work")
bull.stress=0 bull.attacking=true
check(A.cattleThreat(farmer,risk),"native animal aggression blocks cattle work")
bull.attacking=false

SC.Config._setForTests("animalCloseEnabled", oldClose)
local oldMilk = SC.Config._setForTests("animalMilkEnabled", 1)
local data={quantity=5,capacity=10,genetic=20,lactating=true}
function data:getMilkQuantity() return self.quantity end
function data:getMaxMilkActual() return self.capacity end
function data:getMaxMilk() return self.genetic end
function data:isFemale() return true end
function data:canHaveMilk() return self.lactating end
function data:getAttachedPlayer() return self.player end
function data:getAttachedTree() return nil end
function cow:getData() return data end
function cow:getMilkType() return "CowMilk" end
function cow:getBabies() return self.babies or {} end
local milkRow={cattle={animals={}}}
F.hour=12
cow.x,cow.y=2.5,2.5
zone=fresh({cow}) zone.troughs[1].water,zone.troughs[2].feed=100,100
local ordinary,ordinaryWhy=A.candidate(F.base)
check(ordinary and ordinary.operation=="animal_milk" and not ordinary.urgent,
    "ordinary milk job can wait below welfare threshold: op="..tostring(ordinary and ordinary.operation).." reason="..tostring(ordinaryWhy))
local queued=F.job("animal_milk",2,2,ordinary) queued.priority=3
queued.state,queued.blocker,queued.retryAt="blocked","animal_milk_food_storage_missing",F.clock+60000
data.quantity=8
check(A.candidate(F.base)==nil and queued.priority==5 and queued.target.urgent and queued.retryAt==F.clock,
    "a waiting milk job upgrades at the live welfare threshold and reconsiders full storage without creating a duplicate")
data.quantity=5
check(A.milkPlan(cow,milkRow,{}).reserve==0,"adult lactating cow admits at fifty percent")
data.quantity=4.99
check(A.milkPlan(cow,milkRow,{})==nil,"ordinary threshold does not round up")
data.quantity=8
check(A.milkPlan(cow,milkRow,{}).urgent,"eighty percent is welfare priority")
milkRow.cattle.animals={{baby=true,motherId=2}}
local plan=A.milkPlan(cow,milkRow,{})
check(plan.calf and plan.reserve==4,"matching calf retains forty percent of current capacity")
data.quantity=6.99
check(A.milkPlan(cow,milkRow,{})==nil,"nursing cow waits until seventy percent")
check(A.milkPlan(cow,milkRow,{},"job:new")==nil,"newly claimed work revalidates its start threshold")
milkRow.cattle.animals[1].motherId=99
check(not A.milkPlan(cow,milkRow,{}).calf,"known unrelated mother does not reserve every cow")
milkRow.cattle.animals[1].motherId=nil
check(A.milkPlan(cow,milkRow,{})==nil,"unknown mother conservatively reserves every cow")
data.quantity=7
check(A.milkPlan(cow,milkRow,{}).calf,"nursing admission includes exact seventy percent")
cow.stress=40.01
check(A.milkPlan(cow,milkRow,{})==nil,"native spill stress blocks milking")
cow.stress=40
check(A.milkPlan(cow,milkRow,{})~=nil,"exact forty stress remains allowed")
milkRow.cattle.animals={}
cow.babies={calf}
check(A.milkPlan(cow,milkRow,{}).calf,"a native newborn is protected before the next zone census")
cow.babies=nil
cow.stress=0 data.player={}
check(A.milkPlan(cow,milkRow,{})==nil,"led cattle are excluded")
data.player=nil data.lactating=false
check(A.milkPlan(cow,milkRow,{})==nil,"dry cows are excluded despite species milkability")
data.lactating=true
check(A.milkPlan(bull,milkRow,{})==nil and A.milkPlan(calf,milkRow,{})==nil,"bulls and calves cannot be milked")
local savedMilk={milked={["2"]={day=4,jobId="job:daily"}}}
check(A.milkPlan(cow,milkRow,savedMilk)==nil,"saved daily limit survives runtime reset")
check(A.milkPlan(cow,milkRow,savedMilk,"job:daily")~=nil,"the same daily job may make another delivery trip")
F.hour=22
check(A.milkPlan(cow,milkRow,{})==nil,"night policy never permits milking after dark")
F.hour=12
Fluid={CowMilk={}}
local bucket=F.item("Base.Bucket",250)
local fc={amount=0,capacity=10,locked=false}
function fc:getAmount() return self.amount end function fc:getCapacity() return self.capacity end
function fc:isInputLocked() return self.locked end function fc:canAddFluid(fluid) return fluid==Fluid.CowMilk end
function bucket:getFluidContainer() return fc end
check(A.milkContainer(bucket) and SC.FarmWork.isFarmingSupply(bucket),"empty compatible milk container is a Farming supply")
fc.amount=.01
check(not A.milkContainer(bucket),"part-filled containers never receive borrowed milk")
fc.amount=0 fc.locked=true
check(not A.milkContainer(bucket),"input-locked containers fail closed")
fc.locked=false
local projected,weight=U.projectedCarryLoad, U.itemWeight
U.projectedCarryLoad=function() return 8,10 end
U.itemWeight=function() return .5 end
check(math.abs(A.milkRoom(farmer,bucket,false)-1.4)<.001,"load projection reserves shell weight and carrying headroom")
U.projectedCarryLoad=function() return 0,20 end
local small=F.item("Base.Bucket",251)
function small:getFluidContainer()
    return {getAmount=function() return 0 end,getCapacity=function() return 1 end,
        isInputLocked=function() return false end,canAddFluid=function() return true end}
end
F.addStorage("storage:milk-buckets","farming",{small,bucket})
local loanState={jobId="job:milk"}
local borrowed=SC.FarmWork.animalSupport.borrow(farmer,{},F.job("animal_milk",2,2),loanState,
    A.milkContainer,{"farming"},"milk-rank",function(item) return A.milkRoom(farmer,item,false) end)
check(borrowed and loanState.borrowed and loanState.borrowed.item==bucket,
    "bounded borrowing chooses the largest safe container even within the same item type")
U.projectedCarryLoad,U.itemWeight=projected,weight
SC.Config._setForTests("animalCattleEnabled", oldCattle)
SC.Config._setForTests("animalMilkEnabled", oldMilk)
-- Destination fallback, urgent staging and exact postcondition recovery.
F.reset()
local storageLookup=SC.BaseLife.storage
SC.BaseLife.storage=function(id)
    for _,row in ipairs(F.storages) do if row.id==id then return row end end
end
local deliveryActor=F.actor("milk-delivery",4,4)
local source,sourceItems=F.addStorage("storage:milk-source","farming",{})
local freshStorage,freshItems=F.addStorage("storage:milk-fresh","fresh_food",{})
local regular,regularItems=F.addStorage("storage:milk-regular","food",{})
local bucket=F.item("Base.Bucket",301)
local fluid={amount=1.9}
function fluid:getAmount() return self.amount end
function fluid:isPureFluid(kind) return kind==Fluid.CowMilk end
function bucket:getFluidContainer() return fluid end
deliveryActor.inventory:AddItem(bucket)
local job=F.job("animal_milk",4,4,{cowId=42,nativeZoneId="42",deviceKey="animal:42"})
local receipt=SC.FarmWork.animalSupport.receipt(deliveryActor,job,"borrowed",bucket,source)
receipt.milk={version=1,cowId=42,zoneId="42",day=4,fluid="CowMilk",before=0,after=1.9,litres=1.9,lost=0}
job.target.milkReceiptId=receipt.id
local deliveryState={outputs={{item=bucket,receiptId=receipt.id,milk=true,category="fresh_food"}}}
local room=SC.WorkTransport.hasRoom
SC.WorkTransport.hasRoom=function(container) return container~=freshItems and container.room~=false end
check(A.milkDestination(deliveryActor,bucket)==regular,"full fresh storage falls back to permitted regular food")
regularItems.room=false
check(A.milkDestination(deliveryActor,bucket)==nil,"full stores do not masquerade as a destination")
local moved,why=A.deliverMilk(deliveryActor,{},job,deliveryState)
check(not moved and why=="animal_milk_food_storage_missing" and bucket:getContainer()==deliveryActor.inventory,
    "ordinary full storage preserves the exact carried container")
do
    -- Drive the actual milk delivery blocker through a leased camp job.
    local fixture,life=SC.BaseLife,F.realBaseLife
    SC.BaseLife=life
    life.reset()
    local owner=deliveryActor.id
    check(life.create(F.square(4,4),"Milk camp") and life.assign(owner,"farmer",true),
        "create a camp for the milk retry")
    local added,row=life.enqueueJob({type="farm",target=job.target,assignedId=owner})
    check(added and life.claimJob(owner)==row,"the farmer leases the milk job")
    row.attempts=7
    check(life.blockJob(row.id,owner,why) and row.state=="blocked" and row.reservedBy==nil
        and row.blocker==why and row.attempts==7 and row.retryAt==F.clock+60000
        and not life.jobRetryDue(row,F.clock+59999) and life.jobRetryDue(row,F.clock+60000),
        "full milk storage releases the worker for one minute without adding a failure")
    life.reset()
    SC.BaseLife=fixture
    check(bucket:getContainer()==deliveryActor.inventory and SC.FarmWork.isItemProtected(bucket),
        "the storage wait keeps the exact milk vessel protected")
end
receipt.milk.urgent=true
moved,why=A.deliverMilk(deliveryActor,{},job,deliveryState)
check(not moved and bucket:getContainer()==sourceItems and receipt.phase=="recovery"
    and receipt.milk.staged and SC.FarmWork.isItemProtected(bucket),
    "urgent milk is physically staged and protected in its exact Farming source")
check(A.retryDelay(job,"animal_milk_food_storage_missing")==60000,"full milk storage uses the shared minute")
for _,spec in ipairs({{"animal_manure","animal_manure_storage_missing"},
    {"animal_manure_move","animal_manure_capacity"},{"animal_shear","animal_wool_storage_missing"},
    {"animal_shear","animal_shear_tool_unavailable"},{"animal_milk","animal_milk_container_unavailable"}}) do
    local animalJob={type="farm",target={operation=spec[1]}}
    local _,delay=SC.CampJobs.matchRetryRule("blockOverride",animalJob,spec[2])
    check(delay==60000,"animal prerequisite uses the shared minute for "..spec[2])
end
check(A.retryDelay({type="farm",target={operation="animal_manure"}},"animal_manure_changed")==nil,
    "a changed manure item does not invent a prerequisite delay")
-- Rebuild only runtime state: the actual item and its fluid are not recreated.
local state={}
moved,why=A.updateMilk(deliveryActor,{},job,{},state)
check(not moved and why=="animal_milk_food_storage_missing" and bucket:getContainer()==sourceItems,
    "a resumed staged load waits in place while storage remains full")
regularItems.room=true
F.returnMode="pending"
A.updateMilk(deliveryActor,{},job,{},state)
check(bucket:getContainer()==deliveryActor.inventory and state.outputs[1].item==bucket,
    "restored staging withdraws only the exact receipted bucket")
F.returnMode="complete"
A.updateMilk(deliveryActor,{},job,{},state)
check(receipt.phase=="delivered" and bucket:getContainer()==regularItems and not SC.FarmWork.isItemProtected(bucket),
    "verified food deposit closes ownership and releases the same container")
check(job.target.milkReceiptId==nil,"verified delivery clears its pointer before another worker can compact terminal receipts")
-- A crash after physical transfer but before receipt commit leaves no marker.
receipt.phase,receipt.milk.destinationStorageId="depositing",regular.id
job.target.milkReceiptId=receipt.id
bucket.modData[SC.FarmWork.ITEM_MARKER]=nil
state={}
A.updateMilk(deliveryActor,{},job,{},state)
check(receipt.phase=="delivered" and bucket:getContainer()==regularItems and fluid.amount==1.9,
    "reload recognizes the expected native identity already at its destination without replaying milk")
regularItems:Remove(bucket) sourceItems:AddItem(bucket)
bucket.modData[SC.FarmWork.ITEM_MARKER]=receipt.id receipt.phase="recovery"
check(SC.FarmWork.cancelJob(job.id,"cancelled") and receipt.phase=="returned"
    and bucket:getContainer()==sourceItems and not SC.FarmWork.isItemProtected(bucket) and fluid.amount==1.9,
    "cancellation after reload releases a verified staged source container without pouring away its milk")
receipt.phase="recovery" bucket.modData[SC.FarmWork.ITEM_MARKER]=receipt.id
F.actors[deliveryActor.id]=nil
check(not SC.FarmWork._settleLostCarrierForTests(receipt,1000),"a missing carrier retains the normal grace period")
check(SC.FarmWork._settleLostCarrierForTests(receipt,122000) and receipt.phase=="returned"
    and not SC.FarmWork.isItemProtected(bucket) and bucket:getContainer()==sourceItems and fluid.amount==1.9,
    "a lost carrier releases the exact staged cargo in camp instead of treating it as lost milk")
SC.WorkTransport.hasRoom=room
SC.BaseLife.storage=storageLookup

-- A moving cow is held only for the owned, bounded native-style approach.
SC.Config._setForTests("animalCattleEnabled", 1)
SC.Config._setForTests("animalMilkEnabled", 1)
zone=fresh({cow},6,6) data.quantity=9
cow.x,cow.y=4.5,4.5
local behavior={paused=false}
function behavior:setBlockMovement(paused) self.paused=paused end
function cow:getBehavior() return behavior end
function cow:getAttachmentWorldPos() return {x=function() return 5.5 end,y=function() return 4.5 end} end
local free=U.isSquareFree
local request=SC.Navigation.request
SC.Navigation.request=function() return true,"approaching" end
U.isSquareFree=function() return true end
F.base.zones[1].x1,F.base.zones[1].x2=-40,-25
local reachSide=A.milkSide(F.actor("milk-reach",4,4),cow)
check(reachSide and reachSide.x==5.5,
    "a cow outside camp retains its usable milking side inside thirty-tile work reach")
F.base.zones[1].x2=-26
check(A.milkSide(F.actor("milk-too-far",4,4),cow)==nil,
    "a milking attachment beyond thirty tiles is never approached")
F.base.zones[1].x1,F.base.zones[1].x2=0,40
U.projectedCarryLoad=function() return 0,20 end
U.itemWeight=function() return .5 end
local approachActor=F.actor("milk-approach",6,6)
local empty=F.item("Base.Bucket",302)
function empty:getFluidContainer() return fc end
fc.amount,fc.capacity,fc.locked=0,10,false
F.addStorage("storage:approach-bucket","water",{empty})
local target
for _=1,12 do target=A.candidate(F.base) if target then break end end
check(target and target.operation=="animal_milk","bounded audit admits the approach fixture")
local approachJob=F.job("animal_milk",4,4,target)
local approachState={}
A.updateMilk(approachActor,{},approachJob,{},approachState)
A.updateMilk(approachActor,{},approachJob,{},approachState)
check(behavior.paused,"owned approach borrows from Water storage and uses vanilla's movement hold")
A.cancel(approachActor,approachJob,approachState,"cancelled")
check(not behavior.paused and fc.amount==0,"cancellation releases the cow without changing milk or cargo")
A.updateMilk(approachActor,{},approachJob,{},approachState)
F.clock=F.clock+25001
local okay,why=A.updateMilk(approachActor,{},approachJob,{},approachState)
check(not okay and why=="animal_milk_approach_timeout" and not behavior.paused,
    "a stalled approach times out and releases its exact cow: "..tostring(okay).."/"..tostring(why).."/"..tostring(behavior.paused))
U.isSquareFree,U.projectedCarryLoad,U.itemWeight=free,projected,weight
SC.Config._setForTests("animalCattleEnabled", oldCattle)
SC.Config._setForTests("animalMilkEnabled", oldMilk)
SC.Navigation.request=request
F.reset()
F.base.zones={{kind="area",x1=1,y1=1,x2=2,y2=1,z=0}}
local troughDonor=F.waterSource(F.square(1,1),true)
function troughDonor:getMaxFeed() return 100 end
F.square(2,1)
local searchState,found,reason={},nil,nil
for _=1,4 do
    found,reason=SC.FarmWork.animalSupport.findWater(F.actor("trough-water",1,1),searchState,F.base.zones[1])
    if reason~="water_source_scanning" then break end
end
check(not found and reason=="water_source_missing","animal trough water cannot become its own refill donor")
local donor=F.waterSource(F.square(2,1),true)
donor.x,donor.y,donor.z=2,1,0
for _=1,4 do
    found,reason=SC.FarmWork.animalSupport.findWater(F.actor("trough-water",1,1),searchState,F.base.zones[1])
    if found then break end
end
check(found==donor,"bounded water search selects an actual donor")
searchState.waterCandidates=nil
check(SC.FarmWork.animalSupport.findWater(F.actor("trough-water",1,1),searchState,F.base.zones[1])==donor
    and searchState.waterCandidates==nil,"walking keeps the selected donor without scanning again")
donor.fluidAmount=0
check(SC.FarmWork.animalSupport.findWater(F.actor("trough-water",1,1),searchState,F.base.zones[1])~=donor,
    "a drained retained donor is invalidated")
-- A stressed grazer must receive care even when milking is paused for stress.
local calmCow=animal(901,"cow",false,true)
calmCow.stress=50
function calmCow:canBePet() return true end
SC.Config._setForTests("animalCattleEnabled", 1)
local calmZone=fresh({calmCow},10,10)
calmCow.square=F.squares["4:4:0"]
for _,trough in ipairs(calmZone.troughs) do trough.water,trough.feed=100,100 end
local function careCandidate()
    for _=1,24 do
        local result=A.candidate(F.base)
        F.clock=F.clock+501
        if result then return result end
    end
end
local calmTarget=careCandidate()
check(calmTarget and calmTarget.operation=="animal_soothe","cattle-only pens admit native soothing")
local pausedMilk=F.job("animal_milk",4,4,{animal=true,deviceKey=calmTarget.deviceKey,state="blocked"})
pausedMilk.blocker="animal_milk_stressed"
calmTarget=careCandidate()
check(calmTarget and calmTarget.operation=="animal_soothe","stress-paused milking permits a calming visit")
local calming=F.job("animal_soothe",4,4,calmTarget)
check(not careCandidate(),"an existing calming visit prevents duplicate jobs")
calming.state="completed" pausedMilk.state="active" pausedMilk.reservedBy="milker"
check(not careCandidate(),"active milking still excludes simultaneous animal handling")
SC.Config._setForTests("animalCattleEnabled", oldCattle)
-- Sorted water and work vessels remain eligible milk supplies. Urgent full-
-- storage recovery keeps the exact source receipt through stage and release.
for _, category in ipairs({"water","tools","crafting"}) do
    SC.FarmWork.reset();F.reset()
    SC.BaseLife.storage=function(id)
        for _, row in ipairs(F.storages) do if row.id==id then return row end end
    end
    local worker=F.actor("milk-source-"..category,4,4)
    local source,items=F.addStorage("source:"..category,category,{})
    check(A.milkSupplyStorage(source),"typed "..category.." shelf is an eligible milk source")
    local vessel=F.item("Base.Bucket",900+#category)
    local fc={amount=1.9}
    function fc:getAmount() return self.amount end
    function fc:isPureFluid(kind) return kind==Fluid.CowMilk end
    function vessel:getFluidContainer() return fc end
    worker.inventory:AddItem(vessel)
    local milkJob=F.job("animal_milk",4,4,{cowId=42,nativeZoneId="42",deviceKey="animal:42"})
    local receipt=SC.FarmWork.animalSupport.receipt(worker,milkJob,"borrowed",vessel,source)
    receipt.milk={version=1,cowId=42,zoneId="42",day=4,fluid="CowMilk",before=0,after=1.9,litres=1.9,lost=0,urgent=true}
    milkJob.target.milkReceiptId=receipt.id
    local state={outputs={{item=vessel,receiptId=receipt.id,milk=true,category="fresh_food"}}}
    local moved,why=A.deliverMilk(worker,{},milkJob,state)
    check(not moved and why=="animal_milk_food_storage_missing" and vessel:getContainer()==items
        and receipt.milk.staged and SC.FarmWork.isItemProtected(vessel),
        "urgent milk stages its exact loan safely on "..category)
    check(A.releaseStagedMilk(receipt) and receipt.phase=="returned"
        and vessel:getContainer()==items and not SC.FarmWork.isItemProtected(vessel),
        "staged milk releases the exact "..category.." source marker for later food delivery")
end
for _, category in ipairs({"valuables","memorial","general"}) do
    check(not A.milkSupplyStorage({category=category}),category.." is not an automatic milk supply source")
end
SC_TEST_REPORT="CATTLE_WORK_PASS checks="..checks
print(SC_TEST_REPORT)
