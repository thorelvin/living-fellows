-- SPDX-License-Identifier: MIT
-- Disposable clone only. One fresh companion runs real vanilla work actions
-- through the production native action layer: chopping a tree, harvesting,
-- collecting an egg, shearing and milking. It also makes the mod's own fishing
-- and stitch-removal award calls and reads a skill book's multiplier. Each step
-- records the companion's native XP gain; the observer's XP must not move.
-- The stage then saves the world. The resume run checks the XP and the book
-- multiplier after a real reload.
local Probe = {}
local PIN = {x=6444,y=5461,z=0}
local PROOF = "SCSkillTrainingProof"
local TRACKED = {"Strength","Axe","Maintenance","Farming","Husbandry","Fishing","Doctor","Woodwork"}

local function call(o,m,...)
    if o==nil then return nil end
    local okay,value=pcall(function(...) return o[m](o,...) end,...)
    if okay then return value end
    return nil
end
local function num(v,d) return tonumber(tostring(v)) or d or 0 end
local function format(v) return string.format("%.2f",num(v)) end
local function square(x,y) return getCell():getGridSquare(math.floor(x),math.floor(y),0) end
local function xp(a,key) return num(Perks[key] and call(call(a,"getXp"),"getXP",Perks[key])) end
local function snapshot(a)
    local values={}
    for _,key in ipairs(TRACKED) do values[key]=xp(a,key) end
    return values
end
local function changes(before,after)
    local parts,total={},0
    for _,key in ipairs(TRACKED) do
        local gain=num(after[key])-num(before[key])
        if math.abs(gain)>0.0001 then parts[#parts+1]=key .. "=" .. format(gain);total=total+math.abs(gain) end
    end
    return #parts>0 and table.concat(parts,";") or "none",total
end
local function free(sq)
    return sq and sq:TreatAsSolidFloor() and not sq:isSolid() and not sq:isSolidTrans()
        and sq:getTree()==nil and sq:getVehicleContainer()==nil
end
local function queueEmpty(a)
    local queue=ISTimedActionQueue.getTimedActionQueue(a)
    return not queue or not queue.queue or #queue.queue==0
end
local function place(H,s,x,y)
    local okay,why=H.placeCombatActor(s.actor,{x=x+0.5,y=y+0.5,z=0})
    return okay,why
end

-- Each step stages real objects, starts the production action and waits for
-- the expected perk to rise or the native action to end.
local STEPS
STEPS = {
    -- Camp crops are shared: a crop a companion sows is recorded as the player's,
    -- and the player's own harvest of it earns vanilla XP.
    {name="companion_sows_for_camp",timeout=30000,start=function(H,s,SC,U)
        return Probe.sow(H,s,SC)
    end,
    verify=function(H,s)
        local server=s.sownSquare and SFarmingSystem.instance:getLuaObjectOnSquare(s.sownSquare)
        return server~=nil and server.state=="seeded" and server.owner==0,
            "state=" .. tostring(server and server.state) .. " owner=" .. tostring(server and server.owner)
    end},
    {name="player_harvests_companion_crop",perk="Farming",who="player",timeout=30000,start=function(H,s,SC,U)
        return Probe.playerHarvest(H,s)
    end},
    {name="chop_tree",perk="Strength",timeout=45000,start=function(H,s,SC,U)
        local best,bestDistance
        for dx=-30,30 do for dy=-30,30 do
            local sq=square(PIN.x+dx,PIN.y+dy)
            local tree=sq and sq:getTree()
            if tree then
                local d=dx*dx+dy*dy
                for _,o in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
                    local stand=square(sq:getX()+o[1],sq:getY()+o[2])
                    if free(stand) and (not bestDistance or d<bestDistance) then
                        best={tree=tree,square=sq,stand=stand};bestDistance=d
                    end
                end
            end
        end end
        if not best then return false,"no loaded tree with a free side within 30 tiles" end
        local okay,why=place(H,s,best.stand:getX(),best.stand:getY())
        if not okay then return false,why end
        local axe=s.actor:getInventory():AddItem("Base.Axe")
        if not axe then return false,"axe missing" end
        s.tree,s.treeHealth=best.tree,num(call(best.tree,"getHealth"))
        s.lastHit=getTimestampMs()
        return U.move(s.actor,"walk",{action="chop_tree",tree=best.tree,tool=axe,targetSquare=best.square})
    end,
    poll=function(H,s,SC)
        -- Production LoggingWork emulates the ChopTree event when the stock
        -- animation does not deliver it; use exactly that fallback.
        local health=num(call(s.tree,"getHealth"),s.treeHealth)
        if health<s.treeHealth then s.treeHealth=health;s.lastHit=getTimestampMs() end
        if getTimestampMs()-s.lastHit>=6000 and getTimestampMs()-(s.emulatedAt or 0)>=1500
            and SC.NativeActions.emulateWorkEvent then
            s.emulatedAt=getTimestampMs();s.emulated=(s.emulated or 0)+1
            SC.NativeActions.emulateWorkEvent(s.actor,"chop_tree","ChopTree")
        end
    end,
    note=function(s) return "emulated_events=" .. tostring(s.emulated or 0) end},
    {name="harvest_own_crop",perk="Farming",timeout=30000,start=function(H,s,SC,U)
        return Probe.harvest(H,s,SC,s.actor:getPlayerNum())
    end},
    {name="harvest_player_crop",perk="Farming",timeout=30000,start=function(H,s,SC,U)
        -- Vanilla pays only the planter; the mod shares camp crops.
        return Probe.harvest(H,s,SC,0)
    end},
    {name="collect_egg",perk="Husbandry",timeout=20000,start=function(H,s,SC,U)
        local sq=square(s.base.x+4,s.base.y-3)
        local hd=HutchDefinitions.hutchs.hutchhen
        local hutch=IsoHutch.new(sq,false,hd.baseSprite,hd,nil)
        local nest=hutch and hutch:getNestBox(0)
        local egg=instanceItem("Base.Egg")
        if not nest or not egg then return false,"hutch or egg missing" end
        nest:addEgg(egg)
        if nest:getEggsNb()<1 then return false,"egg was not added" end
        local okay,why=place(H,s,s.base.x+3,s.base.y-1)
        if not okay then return false,why end
        return SC.NativeActions.startAnimal(s.actor,{operation="animal_egg",nest=nest,object=hutch,
            validate=function() return true end})
    end},
    {name="shear_sheep",perk="Husbandry",timeout=60000,start=function(H,s,SC,U)
        local ewe,why=Probe.ewe(H,s)
        if not ewe then return false,why end
        local shears=s.actor:getInventory():AddItem("Base.SheepShears")
        if not shears then return false,"shears missing" end
        return SC.NativeActions.startAnimal(s.actor,{operation="animal_shear",object=ewe,item=shears,
            validate=function() return true end,shearOwns=function() return true end,
            shearResult={before=function() return true,{} end,after=function() return true end}})
    end},
    {name="milk_ewe",perk="Husbandry",timeout=60000,start=function(H,s,SC,U)
        local ewe=s.ewe
        if not ewe then return false,"ewe missing" end
        call(call(ewe,"getBehavior"),"setBlockMovement",true)
        local okay,why=place(H,s,math.floor(ewe:getX())-1,math.floor(ewe:getY()))
        if not okay then return false,why end
        local bucket=s.actor:getInventory():AddItem("Base.Bucket")
        if not bucket then return false,"bucket missing" end
        bucket:getFluidContainer():Empty()
        return SC.NativeActions.startAnimal(s.actor,{operation="animal_milk",object=ewe,item=bucket,
            validate=function() return true end,milkGuard=function() return true end,
            milkCommit=function() return true end,milkResult={}})
    end},
    {name="fishing_award",perk="Fishing",instant=true,start=function(H,s)
        -- The award line SCFishing makes for a companion's catch.
        local okay=pcall(addXp,s.actor,Perks.Fishing,2)
        return okay,"addXp(actor, Perks.Fishing, 2)"
    end},
    {name="stitch_removal_award",perk="Doctor",instant=true,start=function(H,s)
        -- The award line SCMedicalMaintenance makes when a companion removes stitches.
        local okay=pcall(addXp,s.actor,Perks.Doctor,15)
        return okay,"addXp(actor, Perks.Doctor, 15)"
    end},
}

function Probe.harvest(H,s,SC,owner)
    if not s.plot then
        s.plots=(s.plots or 0)+1
        local sq=square(s.base.x-4+s.plots*2,s.base.y+4)
        if not sq then return false,"plot square missing" end
        SFarmingSystem.instance:plow(sq)
        local plant=SFarmingSystem.instance:getLuaObjectOnSquare(sq)
        if not plant then return false,"native plow failed" end
        plant:seed("Carrots",5)
        plant.hasVegetable=true;plant.owner=owner;plant.health=80;plant.badCare=false
        plant:saveData()
        s.plot={square=sq,at=getTimestampMs()}
        return nil,"pending"
    end
    -- The client farming system learns about a new plant asynchronously.
    local sq=s.plot.square
    local client=CFarmingSystem.instance:getLuaObjectOnSquare(sq)
    if client then client:updateFromIsoObject() end
    if not client or not client:canHarvest() then
        if getTimestampMs()-s.plot.at<8000 then return nil,"pending" end
        s.plot=nil
        return false,client and ("client plant state=" .. tostring(client.state) .. " vegetable="
            .. tostring(client.hasVegetable)) or "no client plant"
    end
    s.plot=nil
    local okay,why=place(H,s,sq:getX(),sq:getY()-1)
    if not okay then return false,why end
    s.lastOwner=owner
    return SC.NativeActions.startFarm(s.actor,{operation="harvest",plant=client})
end

function Probe.sow(H,s,SC)
    if not s.sowPlot then
        s.plots=(s.plots or 0)+1
        local sq=square(s.base.x-4+s.plots*2,s.base.y+4)
        if not sq then return false,"plot square missing" end
        SFarmingSystem.instance:plow(sq)
        if not SFarmingSystem.instance:getLuaObjectOnSquare(sq) then return false,"native plow failed" end
        s.sowPlot={square=sq,at=getTimestampMs()}
        return nil,"pending"
    end
    local sq=s.sowPlot.square
    local client=CFarmingSystem.instance:getLuaObjectOnSquare(sq)
    if not client then
        if getTimestampMs()-s.sowPlot.at<8000 then return nil,"pending" end
        s.sowPlot=nil
        return false,"no client plot"
    end
    s.sowPlot=nil
    s.sownSquare=sq
    local props=farming_vegetableconf and farming_vegetableconf.props and farming_vegetableconf.props.Carrots
    local seed=props and s.actor:getInventory():AddItem(props.seedName)
    if not seed then return false,"carrot seed missing" end
    local okay,why=place(H,s,sq:getX(),sq:getY()-1)
    if not okay then return false,why end
    return SC.NativeActions.startFarm(s.actor,{operation="sow",item=seed,cropType="Carrots",plant=client})
end

function Probe.playerHarvest(H,s)
    local sq=s.sownSquare
    local server=sq and SFarmingSystem.instance:getLuaObjectOnSquare(sq)
    if not server then return false,"sown crop missing" end
    if not s.ripened then
        server.hasVegetable=true;server.health=80;server.badCare=false
        server:saveData()
        s.ripened=getTimestampMs()
        return nil,"pending"
    end
    local client=CFarmingSystem.instance:getLuaObjectOnSquare(sq)
    if client then client:updateFromIsoObject() end
    if not client or not client:canHarvest() then
        if getTimestampMs()-s.ripened<8000 then return nil,"pending" end
        return false,"sown crop is not harvestable"
    end
    ISTimedActionQueue.add(ISHarvestPlantAction:new(H.player,client,100))
    return true,"vanilla ISHarvestPlantAction queued for the player"
end

function Probe.ewe(H,s)
    local definition=AnimalDefinitions.getDef("ewe")
    local breed=definition and definition:getBreedByName("suffolk")
    if not breed then return nil,"native sheep breed missing" end
    local x,y=s.base.x+6,s.base.y+2
    local ewe=addAnimal(getCell(),x,y,0,"ewe",breed,false)
    if not ewe then return nil,"native ewe missing" end
    ewe:addToWorld();ewe:setWild(false);ewe:setDebugStress(0);ewe:setAgeDebug(240)
    ewe:setDebugAcceptance(s.actor,100);ewe:setDebugAcceptance(H.player,100)
    local data=ewe:getData()
    data:setWoolQuantity(data:getMaxWool())
    data:setCanHaveMilk(true);data:setMaxMilkActual(data:getMaxMilk());data:setMilkQuantity(data:getMaxMilkActual()*0.8)
    call(call(ewe,"getBehavior"),"setBlockMovement",true)
    if data:getWoolQuantity()<=0 then return nil,"fleece fixture failed" end
    local okay,why=place(H,s,x-1,y)
    if not okay then return nil,why end
    s.ewe=ewe
    return ewe
end

local function disableArrivals(SC)
    local sandbox=type(SandboxVars)=="table" and SandboxVars.LivingFellows
    for option,key in pairs({EncountersEnabled="productionEncounterEnabled",FirstMeetingEnabled="firstMeetingEnabled",
        HouseholdSpawnsEnabled="factionEnabled",OddballsEnabled="oddballsEnabled",BanditCampsEnabled="banditFactionEnabled"}) do
        if sandbox then sandbox[option]=false end
        SC.Config._setForTests(key, false)
    end
end
-- Measured steps own the companion. Ordinary decisions could start reading or
-- other work that also trains skills, so they are held for the whole probe.
local function holdDecisions(H,SC)
    if H.skillDecision then return end
    H.skillDecision=SC.Decision.update
    SC.Decision.update=function() return true,"skill_training_probe" end
end

function Probe.step(H,current,check,result,setPhase)
    local SC,U=LivingFellows,LivingFellows.GameplayUtil
    H.skill=H.skill or {}
    local s=H.skill
    local function fail(name,detail)
        result("FAIL","skill_" .. name,tostring(detail))
        setPhase("finish",current)
    end
    if H.phase=="skill_training_load" then
        if not s.loadAt then
            disableArrivals(SC);holdDecisions(H,SC)
            H.player:teleportTo(PIN.x+0.5,PIN.y+12.5,0)
            s.loadAt=current
            return
        end
        if current-s.loadAt<1500 or not square(PIN.x,PIN.y) then
            if current-s.loadAt>20000 then return fail("site","pin squares never loaded") end
            return
        end
        H.clearZombiesNear(square(PIN.x,PIN.y),150)
        s.base={x=PIN.x,y=PIN.y}
        s.playerStart=snapshot(H.player)
        local ticket,why=SC.Actor.beginSpawn(square(PIN.x,PIN.y),{recruited=true,
            background={profession="unemployed",aptitude="fast_learner",abilitySeed="skill-training"},
            state={personality={version=2,courage=60,caution=50,compassion=50,practicality=50}},
            identity={forename="Skill",surname="Trainee",gender="woman",outfit="Generic01",visualSeed=2719}})
        if not ticket then return fail("spawn",why) end
        s.ticket=ticket
        setPhase("skill_training_poll",current);return
    end
    if H.phase=="skill_training_poll" then
        local actor,why=SC.Actor.pollSpawn(s.ticket)
        if not actor then
            if why~="spawn_pending" or current-H.phaseStartedAt>15000 then return fail("spawn",why) end
            return
        end
        s.actor,s.id=actor,SC.Registry.idOf(actor)
        SC.Downtime.cancel(actor,"skill_training");SC.Navigation.cancel(actor,"skill_training")
        actor:getStats():set(CharacterStat.ENDURANCE,1);actor:getStats():set(CharacterStat.FATIGUE,0)
        check("skill_companion_xp_class",tostring(call(actor:getXp(),"getClass")):find("SCCompanionXP",1,true)~=nil
                and call(actor,"getCompanionSkillTrainingFailure")=="",
            "xp=" .. tostring(call(actor:getXp(),"getClass")) .. " failure=" .. tostring(call(actor,"getCompanionSkillTrainingFailure")))
        s.step=0
        setPhase("skill_training_next",current);return
    end
    if H.phase=="skill_training_next" then
        s.step=s.step+1
        local step=STEPS[s.step]
        if not step then setPhase("skill_training_book",current);return end
        if current-H.phaseStartedAt<1000 then s.step=s.step-1;return end
        s.subject=step.who=="player" and H.player or s.actor
        s.before=snapshot(s.subject)
        local okay,why=step.start(H,s,SC,U)
        if okay==nil and why=="pending" then s.step=s.step-1;return end
        s.startReason=tostring(why)
        if not okay then
            result("FAIL","skill_" .. step.name,"start refused: " .. tostring(why))
            setPhase("skill_training_next",current);return
        end
        s.stepStarted=current
        setPhase("skill_training_wait",current);return
    end
    if H.phase=="skill_training_wait" then
        local step=STEPS[s.step]
        if step.poll then step.poll(H,s,SC) end
        local subject=s.subject
        local gain=step.perk and xp(subject,step.perk)-num(s.before[step.perk]) or 0
        local ended=current-s.stepStarted>1500 and queueEmpty(subject)
        local timedOut=current-s.stepStarted>(step.timeout or 1000)
        if not (step.instant or gain>0.0001 or ended or timedOut) then return end
        -- One measured award is enough. Release the companion's tracked work
        -- (its own action and its result) the way an ordinary job does.
        if subject==s.actor then SC.NativeActions.cancelWork(s.actor,"skill_training_step")
        elseif gain>0.0001 and not queueEmpty(subject) then pcall(ISTimedActionQueue.clear,subject) end
        if step.verify then
            local okay,detail=step.verify(H,s)
            check("skill_" .. step.name,ended and okay,detail .. " start=" .. s.startReason)
        else
            local text=changes(s.before,snapshot(subject))
            check("skill_" .. step.name,gain>0.0001,"who=" .. (step.who or "companion") .. " perk=" .. step.perk
                .. " gain=" .. format(gain) .. " all=" .. text .. " start=" .. s.startReason
                .. (step.note and (" " .. step.note(s)) or ""))
        end
        -- The observer's XP must not move from here on, apart from its own step.
        if step.who=="player" then s.playerStart=snapshot(H.player) end
        setPhase("skill_training_next",current);return
    end
    if H.phase=="skill_training_book" then
        -- The book multiplier the way SCDowntime applies it, between two equal awards.
        local before=xp(s.actor,"Woodwork")
        addXp(s.actor,Perks.Woodwork,4)
        local base=xp(s.actor,"Woodwork")-before
        addXpMultiplier(s.actor,Perks.Woodwork,3,1,2)
        before=xp(s.actor,"Woodwork")
        addXp(s.actor,Perks.Woodwork,4)
        local booked=xp(s.actor,"Woodwork")-before
        local facts={}
        local _,count=pcall(function() return SCBridge.readSkillMultipliers(s.actor,facts) end)
        check("skill_book_multiplier_applies",base>0 and math.abs(booked-3*base)<0.01,
            "base=" .. format(base) .. " booked=" .. format(booked))
        check("skill_book_multiplier_reported",count==1 and facts[1]=="Woodwork" and facts[2]==3
                and facts[3]==1 and facts[4]==2,
            "count=" .. tostring(count) .. " facts=" .. tostring(facts[1]) .. "/" .. tostring(facts[2])
                .. "/" .. tostring(facts[3]) .. "/" .. tostring(facts[4]))
        local changed,playerTotal=changes(s.playerStart,snapshot(H.player))
        check("skill_observer_xp_unchanged",playerTotal<=0.0001,"observer=" .. changed)
        local saved,document=SC.Runtime.save()
        local entry=saved and document and document.companions and document.companions[s.id]
        local skill
        for _,row in ipairs(entry and entry.skills or {}) do if row.id=="Woodwork" then skill=row end end
        local m=skill and skill.multiplier
        check("skill_book_multiplier_saved",m~=nil and m.value==3 and m.minLevel==1 and m.maxLevel==2,
            "saved=" .. tostring(saved) .. " woodwork=" .. tostring(skill and skill.xp)
                .. " multiplier=" .. tostring(m and m.value))
        local proof=ModData.getOrCreate(PROOF)
        proof.actorId=s.id;proof.base=base
        for _,key in ipairs(TRACKED) do proof[key]=xp(s.actor,key) end
        for _,key in ipairs(TRACKED) do proof["player_" .. key]=xp(H.player,key) end
        result("PASS","skill_training_stage_saved","actor=" .. s.id .. " woodwork=" .. format(proof.Woodwork)
            .. " gains=" .. (changes({},snapshot(s.actor))))
        setPhase("finish",current);return
    end
    if H.phase=="skill_training_resume" then
        holdDecisions(H,SC)
        local proof=ModData.get(PROOF)
        local record=proof and SC.Registry.byId(proof.actorId)
        local actor=record and record.actor
        if not actor or current-H.phaseStartedAt<3000 then
            if current-H.phaseStartedAt>60000 then
                return fail("resume_restore","proof=" .. tostring(proof~=nil) .. " record=" .. tostring(record~=nil))
            end
            return
        end
        local rows={}
        local same=true
        for _,key in ipairs(TRACKED) do
            local delta=xp(actor,key)-num(proof[key])
            if math.abs(delta)>0.01 then same=false end
            rows[#rows+1]=key .. "=" .. format(xp(actor,key)) .. "/" .. format(proof[key])
        end
        check("skill_resume_xp_restored",same,table.concat(rows,";"))
        check("skill_resume_multiplier_restored",math.abs(num(call(actor:getXp(),"getMultiplier",Perks.Woodwork))-3)<0.001,
            "multiplier=" .. tostring(call(actor:getXp(),"getMultiplier",Perks.Woodwork)))
        local facts={}
        local _,count=pcall(function() return SCBridge.readSkillMultipliers(actor,facts) end)
        check("skill_resume_multiplier_range",count==1 and facts[3]==1 and facts[4]==2,
            "count=" .. tostring(count) .. " range=" .. tostring(facts[3]) .. ".." .. tostring(facts[4]))
        local before=xp(actor,"Woodwork")
        addXp(actor,Perks.Woodwork,4)
        local booked=xp(actor,"Woodwork")-before
        check("skill_resume_book_still_applies",math.abs(booked-3*num(proof.base))<0.01,
            "booked=" .. format(booked) .. " base=" .. format(proof.base))
        local playerSame=true
        for _,key in ipairs(TRACKED) do
            if math.abs(xp(H.player,key)-num(proof["player_" .. key]))>0.01 then playerSame=false end
        end
        check("skill_resume_observer_unchanged",playerSame,"observer XP matches the stage")
        check("skill_resume_xp_class",tostring(call(actor:getXp(),"getClass")):find("SCCompanionXP",1,true)~=nil,
            tostring(call(actor:getXp(),"getClass")))
        setPhase("finish",current);return
    end
end
SCRealSandboxHarnessProbes=SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCSkillTrainingProbe=Probe
return Probe
