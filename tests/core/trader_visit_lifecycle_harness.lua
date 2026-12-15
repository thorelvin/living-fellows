-- SPDX-License-Identifier: MIT
if not TRADER_VISIT_TEST then
    local T = { hour=600, time=0, roi=true, actorIndex=0, carIndex=0, records={}, vehicles={} }
    TRADER_VISIT_TEST = T
    LivingFellows = LivingFellows or {}
    local SC = LivingFellows
    local function p(x,y) return {x=x,y=y,z=0} end
    local function list(values)
        return { size=function() return #values end, get=function(_,index) return values[index+1] end }
    end
    local function person(x,y)
        local data,items = {},{}
        return { x=x,y=y,z=0, isDead=function(self) return self.dead == true end,
            getVehicle=function(self) return self.vehicle end, getModData=function() return data end,
            getInventory=function() return {
                getItems=function() return list(items) end,
                AddItem=function(_,item) items[#items+1]=item return item end,
                Remove=function(_,item)
                    for index,value in ipairs(items) do
                        if value == item then table.remove(items,index) return end
                    end
                end,
            } end }
    end
    T.player=person(5,0)
    T.base={id="base:1",core=p(0,0)}
    function getSpecificPlayer(index) if index == 0 then return T.player end end
    function getGameTime()
        return { getWorldAgeHours=function() return T.hour end, getTimeOfDay=function() return 12 end }
    end
    function ZombRand() return 0 end
    Vector3f = { new=function() return {} end }
    function addVehicleDebug(script,_,_,square)
        T.carIndex=T.carIndex+1
        local data,container,door,part,keyData = {},{}, {},{},{}
        local car = { x=square.x,y=square.y,z=0,idx=T.carIndex }
        door.setOpen=function(_,open) door.open=open end
        door.isOpen=function() return door.open end
        door.setLocked=function(_,locked)
            if locked and (car.failedLocks or 0) > 0 then
                car.failedLocks=car.failedLocks-1
                return
            end
            door.locked=locked
        end
        door.isLocked=function() return door.locked end
        part.getDoor=function() return door end
        part.getItemContainer=function() return container end
        part.getContainerCapacity=function() return 30 end
        part.getInventoryItem=function() return {} end
        container.getItems=function() return list(car.cargo or {}) end
        car.getMaxPassengers=function() return 2 end
        car.getCharacter=function(_,seat) if seat == 0 then return car.driver end end
        car.getPartCount=function() return 1 end
        car.getPartByIndex=function() return part end
        car.getModData=function() return data end
        car.getSqlId=function() return car.idx end
        car.getKeyId=function() return 911+car.idx end
        car.getScriptName=function() return script end
        car.getPartById=function() return part end
        car.getBattery=function() return part end
        car.getPassengerDoor=function() return part end
        car.isKeysInIgnition=function() return car.ignition ~= nil end
        car.getCurrentKey=function() return car.ignition end
        car.createVehicleKey=function()
            local key={getModData=function() return keyData end,
                getID=function() return 1400+car.idx end,getKeyId=car.getKeyId}
            car.key=key
            return key
        end
        car.getPassengerPosition=function() return {} end
        car.getPassengerPositionWorldPos=function()
            return { x=function() return car.x end, y=function() return car.y+1 end }
        end
        car.getEnterSeatDistance=function() return 1 end
        car.isEngineRunning=function() return false end
        car.isEngineStarted=function() return false end
        car.isRemovedFromWorld=function() return car.removed == true end
        T.vehicles[car.idx]=car
        return car
    end
    function removeVehicle(_,car)
        assert(car.driver == nil)
        T.vehicles[car.idx]=nil
        car.removed=true
    end
    SC.GameplayUtil = {
        call=function(object,name,...)
            local method=object and object[name]
            if not method then return nil,false end
            return method(object,...),true
        end,
        position=function(object) return object.x,object.y,object.z end,
        distance=function(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2) end,
        gridSquare=function(x,y,z)
            if T.unloaded or (T.blocked and T.blocked.x==x and T.blocked.y==y) then return nil end
            return { x=x,y=y,z=z,getX=function() return x end,getY=function() return y end,
                isOutside=function() return true end }
        end,
        isClearActorSpawnSquare=function() return true end,
        canSee=function() return true end,
    }
    SC.BaseLife={ active=function() return T.base end,isInside=function() return false end }
    SC.TaxiService = {
        outsideRoadsideViews=function(x,y) return math.abs(x) > 24 or math.abs(y) > 24 end,
        isRoadsideSquare=function() return true end,
        canMaterializeRoadsideVisit=function() return true end,
        departureGoal=function() return p(35,0) end,
        planRoadsideVisit=function(_,car)
            if T.noRoad then return nil,"no_road" end
            return { spawn=car and p(car.x,car.y) or p(35,0),pickup=p(7,0) }
        end,
    }
    SC.Registry={ idOf=function(actor) return actor.id end, byId=function(id) return T.records[id] end,
        isValidId=function(id) return type(id)=="string" end }
    function T.create(square,id)
        T.actorIndex=T.actorIndex+1
        local actor=person(square.x,square.y)
        actor.id=id or "native-"..T.actorIndex
        T.records[actor.id]={ actor=actor,id=actor.id,runtime={} }
        return actor
    end
    SC.Actor = {
        beginSpawn=function(square,profile)
            local actor=T.create(square,profile.id)
            assert(profile.initialize(actor))
            return { actor=actor }
        end,
        pollSpawn=function(ticket) return ticket.actor end,
        cancelSpawn=function() return true end,
        remove=function(actor)
            T.records[actor.id]=nil
            return true
        end,
    }
    SC.Persistence = {
        captureRecord=function(record,_,options)
            return { id=record.id,position=p(record.actor.x,record.actor.y),merchantId=options.merchantId,
                capturedKey=record.actor.getInventory().getItems().get(nil,0) }
        end,
        restoreAt=function(saved,square)
            local actor=T.create(square,saved.id)
            if saved.capturedKey then actor:getInventory():AddItem(saved.capturedKey) end
            return actor
        end,
        validateMerchantRecord=function(saved,id) if saved.merchantId==id then return saved end end,
    }
    SC.Senses = { snapshot=function() return { closeThreatCount=T.danger and 1 or 0 } end,
        isCompleteObservation=function(snapshot) return not T.partial and snapshot.closeThreatCount==0 end }
    SC.Navigation = {
        cancel=function() end,
        request=function(actor,square) actor.x,actor.y=square.x,square.y return true end,
    }
    SC.Vehicle = {
        loadedBySqlId=function(sql) return T.vehicles[sql] end,
        preflightDriver=function() return {} end, isStationary=function() return true end,
        exit=function(actor,car)
            actor.vehicle,car.driver,actor.x,actor.y=nil,nil,car.x,car.y+1
            car.failedLocks,T.nextExitLockFailures=T.nextExitLockFailures,nil
            return true
        end,
        recoverDriverKeyAfterExit=function(actor,sql)
            local car=T.vehicles[sql]
            assert(T.expectIgnitionRecovery and car and car.ignition,"unexpected key recovery")
            local key=car.ignition
            car.ignition=nil
            actor:getInventory():AddItem(key)
            T.recoveredKey=key
            return true
        end,
    }
    SC.Driving = {
        takeWheel=function(actor,car) actor.vehicle,car.driver=car,actor return true end,
        drive=function(actor,goal)
            actor.vehicle.x,actor.vehicle.y,actor.x,actor.y=goal.x,goal.y,goal.x,goal.y
            actor.job={result="arrived"}
            T.driveCount=(T.driveCount or 0)+1
            return true
        end,
        jobStatus=function(actor) return actor.job or actor.lastJob end,
        release=function(actor)
            actor.lastJob,actor.job=actor.job or actor.lastJob,nil
            return true
        end,
    }
    T.stockEvents={}
    SC.TraderCatalog = {
        tradeDistance=4,
        get=function(id) return {forename=id,surname="Trader",vehicleScript=id.."Car",vehicleHue=.5} end,
        install=function(actor,visit)
            T.stockEvents[#T.stockEvents+1]={action="install",visitId=visit.id,actorId=actor.id}
            visit.manifest={{sold=false}}
            return true
        end,
        validateManifest=function(visit) return visit.manifest[1].sold==false end,
        clearStock=function(actor,visit)
            T.stockEvents[#T.stockEvents+1]={action="clear",visitId=visit.id,actorId=actor.id}
            return true
        end,
    }
    function T.kick(count)
        for _=1,count do
            T.time=T.time+5000
            SC.TraderVisits.tick(T.time)
        end
    end
    return
end

local T, V = TRADER_VISIT_TEST, LivingFellows.TraderVisits
LivingFellows.Lifecycle.on("actor-transfer", "trade", function() return true end, { order = 10 })
local function due(rotation)
    return {version=1,serial=0,rotation=rotation,wagonNumber=0,baseId="base:1",
        profiles={},notices={},nextCampHour=T.hour-1}
end
assert(V.restore(due(1)))
local originalProof=V.saveProof()
T.kick(4)
assert(not V.tradeActor(T.player,V.actor()),"traveling trader cannot sell")
T.nextExitLockFailures=2
T.kick(2)
local parkingActor=assert(V.actor())
assert(V.active().phase=="parking" and parkingActor:getVehicle()==nil
    and not V.tradeActor(T.player,parkingActor),
    "a native exit followed by failed relocks cannot open trading")
T.kick(1)
local visit,actor=assert(V.active()),assert(V.actor())
assert(visit.phase=="trading",tostring(visit.phase))
local saved=V.export()
assert(V.validate(saved) and originalProof~=V.saveProof(),"round-trip plus change proof")
local carData=saved.profiles.hester.car
local car=T.vehicles[carData.sqlId]
assert(V.ownsVehicle(car) and V.mayDrive(actor,car) and not V.mayDrive(T.player,car))
assert(V.isPrivateKey(car.key) and V.tradeActor(T.player,actor)==visit)
local priorPlayerX, priorPlayerY = T.player.x,T.player.y
T.player.x,T.player.y = actor.x+4,actor.y
assert(V.tradeActor(T.player,actor)==visit,"trade is offered at the exact four-tile boundary")
T.player.x = actor.x+4.5
assert(not V.tradeActor(T.player,actor),"trade is unavailable beyond the transaction's four-tile limit")
T.player.x,T.player.y = priorPlayerX,priorPlayerY
assert(car:getPassengerDoor(0):getDoor():isLocked(),"trade opens after the parked car relocks")
local impostor={getSqlId=car.getSqlId,getScriptName=car.getScriptName,getModData=function() return {} end}
assert(V.ownsVehicle(impostor) and not V.mayDrive(actor,impostor),"SQL alone cannot authorize drive")
T.partial=true
assert(not V.tradeActor(T.player,actor),"incomplete danger check fails closed")
T.partial=nil
T.hour=T.hour+3
T.kick(5)
assert(not V.active() and car.removed and not V.export().profiles.hester.car,
    "empty verified out-of-view car retires before a new key can issue")
assert(actor:getInventory():getItems():size()==0,"retired car's native key is discarded")
assert(T.driveCount==2,"stale arrival from the inbound leg did not skip the drive home")

T.hour=T.hour+200
assert(V.restore(due(1)))
T.kick(4)
visit,actor=assert(V.active()),assert(V.actor())
car=actor:getVehicle()
local exactIgnitionKey=car.key
actor:getInventory():Remove(exactIgnitionKey)
car.ignition,car.x,actor.x=exactIgnitionKey,35,35
local seatedSave=V.export()
local actorId=actor.id
assert(visit.phase=="approaching" and seatedSave.active.wasSeated
    and not seatedSave.active.actorData.capturedKey)
T.records[actorId]=nil
car.driver=nil
T.unloaded=true
assert(V.restore(seatedSave))
T.hour=T.hour+3
T.kick(1)
assert(V.active().phase=="retry" and V.export().profiles.hester.pendingStock,
    "expired unloaded approach preserves stock for its one scheduled retry")
T.hour=V.active().retryDay*24+12
T.unloaded=nil
T.expectIgnitionRecovery=true
T.kick(8)
visit,actor=assert(V.active()),assert(V.actor())
assert(visit.phase=="trading" and actor.id==actorId and T.recoveredKey==exactIgnitionKey
    and car.key==exactIgnitionKey and car.ignition==nil and car:getSqlId()==V.export().profiles.hester.car.sqlId,
    "renewal pockets the same native ignition key without minting another")
T.expectIgnitionRecovery=nil

T.hour=T.hour+200
assert(V.restore(due(2)))
T.kick(7)
visit,actor=assert(V.active()),assert(V.actor())
carData=V.export().profiles.errol.car
car=T.vehicles[carData.sqlId]
assert(visit.wagonNumber==1 and V.mayDrive(actor,car))
assert(V.retainsTradeOwner(actor.id) and not V.retainsTradeOwner("absent")
    and not V.retainsTradeOwner(false), "only the exact known active trader is retained")
local marker=actor:getModData()
marker.LF_TraderId="hester"
assert(not V.retainsTradeOwner(actor.id), "a mismatched loaded merchant tag cannot spend archived authority")
marker.LF_TraderId="errol"
actor.dead=true
assert(not V.retainsTradeOwner(actor.id),"native death immediately ends merchant retention")
assert(V.onActorDeath(actor))
assert(not V.active() and V.export().profiles.errol.dead and V.ownsVehicle(car)
    and not V.mayDrive(actor,car),"named death is persistent and preserves the native reservation")
assert(actor:getInventory():getItems():size()==0,"exact trader key stays out of corpse loot")

T.hour=T.hour+200
assert(V.restore(due(1)))
T.kick(7)
visit,actor=assert(V.active()),assert(V.actor())
carData=V.export().profiles.hester.car
car=T.vehicles[carData.sqlId]
car.cargo={{}}
T.hour=T.hour+3
T.kick(6)
assert(not V.active() and not car.removed and V.ownsVehicle(car),
    "vehicle with foreign physical cargo stays in-world and reserved")

T.hour=T.hour+200
T.noRoad=true
assert(V.restore(due(1)))
T.kick(8)
assert(V.active().traderId=="dovie" and V.active().phase=="trading","no viable road uses the walker")

local cold=V.export()
local coldVisit,coldActor=cold.active.id,cold.active.actorData.id
T.records[coldActor]=nil
T.unloaded=true
assert(V.restore(cold))
T.kick(2)
assert(V.active().id==coldVisit and V.actor()==nil,
    "a still-open unloaded trade can wait for its original scene")
assert(V.retainsTradeOwner(coldActor),"an unloaded active merchant retains its exact trade custody")
T.hour=cold.active.openUntilHour+1
T.kick(2)
local archived=V.export()
assert(not archived.active and archived.profiles.dovie.actorData.id==coldActor
    and archived.profiles.dovie.pendingStock.id==coldVisit and V.validate(archived),
    "elapsed unloaded trade releases the global slot with the exact actor and old stock receipt")
assert(V.retainsTradeOwner(coldActor) and not V.retainsActor(coldActor),
    "archived trade ownership survives without reserving a live runtime actor")

T.unloaded=nil
T.hour=archived.nextCampHour+1
archived.rotation=3
assert(V.restore(archived))
T.kick(8)
visit,actor=assert(V.active()),assert(V.actor())
local events=T.stockEvents
local cleaned,installed=events[#events-1],events[#events]
assert(visit.phase=="trading" and actor.id==coldActor
    and cleaned.action=="clear" and cleaned.visitId==coldVisit and cleaned.actorId==coldActor
    and installed.action=="install" and installed.visitId==visit.id
    and not V.export().profiles.dovie.pendingStock,
    "renewal clears the old manifest from the exact restored actor before issuing new stock")

T.blocked=visit.spawn
T.hour=visit.openUntilHour+1
T.kick(6)
assert(not V.active() and T.records[coldActor]==nil,
    "blocked original walking approach is replaced by a clear offscreen exit")
T.blocked=nil

V.reset()
T.base=nil
T.player.x=100
T.noRoad=false
T.kick(8)
assert(V.active().traderId=="clovis" and V.active().phase=="trading","eligible road can roll Click")
T.hour=T.hour+3
T.kick(6)
assert(not V.active() and V.export().clovisReadyAt==T.hour+240,"road cooldown starts at resolution")
print("trader visit lifecycle passed")
