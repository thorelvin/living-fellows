-- SPDX-License-Identifier: MIT
-- Food beside marked storages that can't be read, in a disposable camp clone.
-- The two lost markers are fixture rows: one on a square that isn't loaded and
-- one whose furniture is gone. The camp, shelf and actions are the real ones.
local Probe={}
local phases={
    {name="lost_storage_other_shelf",hunger=.76,shelf="Base.Crisps",eat=true},
    {name="lost_storage_carried_food",hunger=.76,carried="Base.Crisps",onlyLost=true,eat=true},
    {name="lost_storage_nothing_found",hunger=.82,onlyLost=true},
}

local function clear(container,U)
    local items=container:getItems()
    for index=items:size()-1,0,-1 do
        local item=items:get(index)
        local bag=select(1,U.call(item,"getInventory"))
        if bag then clear(bag,U) end
        if U.instanceOf(item,"Food") then container:Remove(item) end
    end
end

local function selectStorage(SC,U,player)
    for _,row in ipairs(SC.BaseLife.storageRows(nil,true)) do
        local container,object=SC.BaseLife.resolveContainer(row)
        if object and SC.BaseLife.storageAcceptsDeposit(row,container)
            and U.distance(player,object)<=30 then
            local x,y,z=U.position(object)
            for _,offset in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
                local stand=U.gridSquare(x+offset[1],y+offset[2],z)
                if stand and U.isSquareFree(stand) and SC.BaseLife.isInside(stand) then
                    return {row=row,container=container,stand=stand,case=1}
                end
            end
        end
    end
end

local function lostRow(row,name)
    local lost={}
    for key,value in pairs(row) do lost[key]=value end
    lost.id=tostring(row.id)..":"..name
    lost.objectId=tostring(row.objectId)..":"..name
    return lost
end

function Probe.step(H,current,check,result,setPhase)
    local SC,U=LivingFellows,LivingFellows.GameplayUtil
    local function fail(name,why)
        result("FAIL",name,tostring(why))
        setPhase("finish",current)
    end
    if H.phase=="lost_storage_setup" then
        local fixture=selectStorage(SC,U,H.player)
        if not fixture then
            if current-H.phaseStartedAt>20000 then fail("lost_storage_fixture","no nearby usable marked storage") end
            return
        end
        H.lostStorage=fixture
        -- At the default rate Living Fellows keeps a third of any rise in
        -- hunger, also of the values set here. The sandbox option turns that off.
        SC.Config.refreshSandbox({LivingFellows={CompanionNeedsRate=1}})
        for _,actor in ipairs(SC.Registry.living()) do SC.Actor.remove(actor) end
        local ticket,why=SC.Actor.beginSpawn(fixture.stand,{recruited=true,
            identity={forename="Robin",surname="Tester",gender="woman",outfit="Generic01"}})
        if not ticket then return fail("lost_storage_spawn",why) end
        fixture.ticket=ticket
        setPhase("lost_storage_spawn",current)
        return
    end

    local fixture=H.lostStorage
    if H.phase=="lost_storage_spawn" then
        local actor,why=SC.Actor.pollSpawn(fixture.ticket)
        if not actor then
            if why~="spawn_pending" or current-H.phaseStartedAt>12000 then fail("lost_storage_spawn",why) end
            return
        end
        fixture.actor=actor
        SC.Commands.issue(SC.Registry.idOf(actor),"stay",nil,H.player)
        local away=lostRow(fixture.row,"away")
        away.x=away.x+3000
        fixture.lost={away,lostRow(fixture.row,"gone")}
        fixture.row.reserve,fixture.row.reserves=0,{}
        for index,row in ipairs(fixture.lost) do
            local container,_,reason=SC.BaseLife.resolveContainer(row)
            print("[LostStorage] marker "..index.." container="..tostring(container).." reason="..tostring(reason))
            if container then return fail("lost_storage_fixture","a lost marker still resolves") end
        end
        setPhase("lost_storage_prepare",current)
        return
    end

    local actor=fixture.actor
    -- The seed camp's own residents load in over the first seconds. They would
    -- use the same shelf, so the test resident must stay alone.
    for _,other in ipairs(SC.Registry.living()) do
        if other~=actor then SC.Actor.remove(other) end
    end
    local inv=actor:getInventory()
    local case=phases[fixture.case]
    if H.phase=="lost_storage_prepare" then
        if not case then setPhase("finish",current);return end
        if SC.Needs.reset(actor)~=true then
            if current-H.phaseStartedAt>10000 then fail(case.name,"could not release prior needs action") end
            return
        end
        SC.Navigation.cancel(actor,"lost_storage_fixture")
        clear(inv,U)
        clear(fixture.container,U)
        SC.BaseLife.active().storages=case.onlyLost and {fixture.lost[1],fixture.lost[2]}
            or {fixture.lost[1],fixture.lost[2],fixture.row}
        fixture.food=nil
        if case.shelf then fixture.food=fixture.container:AddItem(case.shelf) end
        if case.carried then fixture.food=inv:AddItem(case.carried) end
        if case.eat and not fixture.food then return fail(case.name,"native fixture food unavailable") end
        fixture.lastReason=nil
        actor:getStats():set(CharacterStat.HUNGER,case.hunger)
        actor:getStats():set(CharacterStat.THIRST,0)
        actor:getStats():set(CharacterStat.FATIGUE,.2)
        setPhase("lost_storage_observe",current)
        return
    end

    if current-(fixture.nextAt or 0)<100 then return end
    fixture.nextAt=current
    local stats=actor:getStats()
    local runtime=U.actorState(actor)
    local _,why=SC.Needs.update(actor,H.player,runtime,{commands={recruited=true,order="base_duty",
        commandSerial=SC.Commands.effective(actor).commandSerial}})
    local elapsed=current-H.phaseStartedAt
    local hunger=stats:get(CharacterStat.HUNGER)
    if why~=fixture.lastReason then
        print("[LostStorage] "..case.name.." "..elapsed.."ms "..tostring(why)
            .." hunger="..string.format("%.3f",hunger).." at_camp="..tostring(SC.BaseLife.isInside(actor)))
        fixture.lastReason=why
    end
    local diagnostic=SC.Diagnostics.snapshot()["starving:"..tostring(U.idOf(actor))]
    local reported=diagnostic and diagnostic.lastMessage
    local active=SC.NativeActions.needsStatus(actor)
    if case.eat then
        if hunger<case.hunger-.04 and not active then
            result("PASS",case.name,"hunger="..string.format("%.3f",hunger).." after="..elapsed.."ms")
            fixture.case=fixture.case+1
            setPhase("lost_storage_prepare",current)
        elseif elapsed>45000 then
            fail(case.name,"still hungry, last needs result="..tostring(fixture.lastReason))
        end
    elseif reported then
        result("PASS",case.name,reported)
        fixture.case=fixture.case+1
        setPhase("lost_storage_prepare",current)
    elseif elapsed>45000 then
        fail(case.name,"no starving line, last needs result="..tostring(fixture.lastReason))
    end
end

SCRealSandboxHarnessProbes=SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCLostStorageProbe=Probe
return Probe
