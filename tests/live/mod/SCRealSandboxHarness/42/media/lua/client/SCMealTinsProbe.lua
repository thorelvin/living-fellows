-- SPDX-License-Identifier: MIT
-- Disposable camp clone. Only fixture inputs are created or cleared here.
local Probe={}
local phases={
    {name="borrow_and_return",tin="Base.TinnedBeans",hunger=.76,opener="storage",eat=true},
    {name="two_tins",tin="Base.TinnedBeans",hunger=.95,opener="storage",eat=true,two=true,own=true},
    {name="no_opener",tin="Base.TinnedBeans",hunger=.76,knife=true},
    {name="emergency_knife",tin="Base.TinnedBeans",hunger=.82,knife=true,eat=true},
    {name="dented_tin",tin="Base.DentedCan",hunger=.82,opener="carried"},
}

local function clear(container,SC,U)
    local items=container:getItems()
    for index=items:size()-1,0,-1 do
        local item=items:get(index)
        local bag=select(1,U.call(item,"getInventory"))
        if bag then clear(bag,SC,U) end
        if U.instanceOf(item,"Food") or U.itemHasTag(item,"base:canopener")
            or U.itemHasTag(item,"base:sharpknife") then container:Remove(item) end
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

-- What the game's own craft logic says about the current tin and opener.
local function craftFacts(SC,U,fixture)
    local actor,inv=fixture.actor,fixture.actor:getInventory()
    local out={}
    local function add(name,run)
        local ok,value=pcall(run)
        out[#out+1]=name.."="..(ok and tostring(value) or "ERROR "..tostring(value))
    end
    local Support=SC.NativeActionSupport
    local name=fixture.tin and select(1,U.call(fixture.tin,"getOpeningRecipe"))
    add("recipe",function() return name end)
    add("tin_carried",function() return inv:contains(fixture.tin) end)
    add("tool_carried",function() return fixture.tool~=nil and inv:contains(fixture.tool) end)
    if fixture.tool and not U.itemHasTag(fixture.tool,"base:canopener") then
        name=tostring(name).."WithKnifeOrSharpStoneFlake"
    end
    add("tin_accepted",function() return SC.NativeHabitActions.tinAccepts(name,actor,fixture.tin,false) end)
    add("tool_accepted",function() return SC.NativeHabitActions.tinAccepts(name,actor,fixture.tool,true) end)
    add("surface",function() return SC.NativeHabitActions.tinSurface(actor)~=nil end)
    if Support then
        local recipe=Support.craftRecipe(name)
        local logic
        add("logic",function()
            logic=HandcraftLogic.new(actor,nil,nil)
            logic:setContainers(Support.newJavaList({inv}))
            logic:setRecipe(recipe)
            logic:setTargetVariableInputRatio(1)
            logic:setManualSelectInputs(true)
            return true
        end)
        add("inputs",function()
            local _,manual=SC.NativeHabitActions.tinRecipe(name,actor,fixture.tin,fixture.tool)
            if not manual then return "none" end
            local text=""
            for io,item in pairs(manual) do
                text=text..io..":"..tostring(logic:setManualInputsFor(recipe:getIOForIndex(io),Support.newJavaList({item})))..","
            end
            return text
        end)
        add("can_perform",function() return logic:canPerformCurrentRecipe() end)
    end
    return table.concat(out," ")
end

local PROOF="LF_MealTinsLoanProbe"

local function openerIn(container,U)
    local items=container:getItems()
    for index=0,items:size()-1 do
        if U.itemType(items:get(index))=="Base.P38" then return items:get(index) end
    end
end

-- A square beside a door where a guard can be posted, near the player.
local function doorPost(SC,U,player)
    local x,y,z=U.position(player)
    for radius=2,25 do
        for dx=-radius,radius do
            for dy=-radius,radius do
                if math.max(math.abs(dx),math.abs(dy))==radius then
                    local square=U.gridSquare(math.floor(x)+dx,math.floor(y)+dy,z)
                    local post=square and SC.GuardPost.detect(square,square)
                    if post and post.kind=="door" then return square,post end
                end
            end
        end
    end
end

-- The stage run's second companion guards a door over the save. True when
-- she stands on her side of it.
local function postGuard(H,current,result,setPhase,SC,U)
    local function fail(why)
        result("FAIL","guard_posted",tostring(why))
        setPhase("finish",current)
    end
    local guard=H.tinGuard
    if not guard then
        local square=doorPost(SC,U,H.player)
        if not square then return fail("no door near the player") end
        local ticket,why=SC.Actor.beginSpawn(square,{recruited=true,
            identity={forename="Iris",surname="Kane",gender="woman",outfit="Generic01"}})
        if not ticket then return fail(why) end
        H.tinGuard={ticket=ticket,square=square}
        return
    end
    if not guard.actor then
        local actor,why=SC.Actor.pollSpawn(guard.ticket)
        if not actor then
            if why~="spawn_pending" then fail(why) end
            return
        end
        guard.actor,guard.id=actor,SC.Registry.idOf(actor)
        SC.Commands.issue(guard.id,"guard",{square=guard.square},H.player)
        guard.at=current
        return
    end
    if guard.side then return true end
    local state=SC.Commands.peek(guard.actor)
    if state and state.order=="guard" and state.guardSide then
        guard.side={x=state.guardSide.x,y=state.guardSide.y}
        result("PASS","guard_posted","side="..guard.side.x..","..guard.side.y)
        return true
    end
    if current-guard.at>10000 then fail("order="..tostring(state and state.order)) end
end

local function checkGuard(H,current,result,SC)
    local proof=ModData.get(PROOF).guard
    if not proof or H.tinGuardSeen then return end
    local record=SC.Registry.byId(proof.id)
    local state=record and record.actor and SC.Commands.peek(record.actor)
    if not state then
        if current-H.startedWatching>60000 then H.tinGuardSeen=true;result("FAIL","guard_keeps_side","she never loaded") end
        return
    end
    H.tinGuardSeen=true
    local side=state.guardSide
    local kept=state.order=="guard" and side and side.x==proof.side.x and side.y==proof.side.y
    result(kept and "PASS" or "FAIL","guard_keeps_side","saved="..proof.side.x..","..proof.side.y.." order="..tostring(state.order)
        .." side="..tostring(side and side.x..","..side.y))
end

-- "elsewhere": the opener sits in a bag, its shelf is unmarked and another
-- container is a marked Tools storage.
local function moveShelf(SC,U,actor,tool,proof)
    local first,object=SC.BaseLife.resolveContainer(SC.BaseLife.storage(proof.row))
    if not object then return nil,"the first shelf is not loaded" end
    local x,y,z=U.position(object)
    local ok,why
    for radius=1,12 do
        for dx=-radius,radius do
            for dy=-radius,radius do
                local square=math.max(math.abs(dx),math.abs(dy))==radius and U.gridSquare(x+dx,y+dy,z)
                local objects=square and square:getObjects()
                for index=0,(objects and objects:size() or 0)-1 do
                    local other=objects:get(index)
                    local container=other~=object and other:getContainer()
                    if container and container~=first and not U.instanceOf(other,"IsoDeadBody")
                        and container:getEffectiveCapacity(actor)-container:getCapacityWeight()>2 then
                        ok,why=SC.BaseLife.registerStorage(other,"tools",container)
                        if ok then
                            local bag=actor:getInventory():AddItem("Base.Bag_Schoolbag")
                            actor:getInventory():Remove(tool)
                            bag:getItemContainer():AddItem(tool)
                            local removed,reason=SC.BaseLife.removeStorage(proof.row)
                            if not removed then return nil,"unmark: "..tostring(reason) end
                            return {first=first,shelf=container,bag=bag,row=why.id}
                        end
                    end
                end
            end
        end
    end
    return nil,"no second container: "..tostring(why)
end

-- The clone a stage run saved while the opener was borrowed. Living Fellows'
-- own loop does the rest here: the probe only gives the order and watches.
local function resumeLoan(H,current,result,setPhase,SC,U)
    local proof=ModData.get(PROOF)
    local function finish(kind,name,why)
        result(kind,name,tostring(why))
        if kind=="FAIL" then setPhase("finish",current) end
    end
    if not proof then return finish("FAIL","loan_seed","this save has no borrowed opener") end
    local record=SC.Registry.byId(proof.id)
    local actor=record and record.actor
    if not actor then
        if current-H.phaseStartedAt>60000 then finish("FAIL","loan_borrower_loaded",proof.id) end
        return
    end
    H.startedWatching=H.startedWatching or current
    checkGuard(H,current,result,SC)
    local loan=record.state and record.state.downtime and record.state.downtime.tinLoan
    if not H.tinLoanSeen then
        local tool=openerIn(actor:getInventory(),U)
        if not loan or not tool or not tool:getModData().LF_MealTinLoan then
            return finish("FAIL","loan_survives_load","loan="..tostring(loan~=nil).." carried="..tostring(tool~=nil)
                .." marked="..tostring(tool and tool:getModData().LF_MealTinLoan))
        end
        H.tinLoanSeen=true
        finish("PASS","loan_survives_load","the opener is carried, marked and on the saved loan")
        if H.config.meal_tins_loan=="elsewhere" then
            local moved,problem=moveShelf(SC,U,actor,tool,proof)
            if not moved then return finish("FAIL","shelf_moved",problem) end
            H.tinMoved=moved
        end
        actor:getStats():set(CharacterStat.HUNGER,0)
        SC.Commands.issue(proof.id,"base_duty",nil,H.player)
        setPhase("meal_tin_loan_return",current)
        return
    end
    local moved=H.tinMoved
    local shelf=moved and moved.shelf or SC.BaseLife.resolveContainer(SC.BaseLife.storage(proof.row))
    local tool=shelf and openerIn(shelf,U)
    if moved and (openerIn(moved.first,U) or tool and openerIn(moved.bag:getItemContainer(),U)) then
        return finish("FAIL","loan_returned_after_load","the opener is on the unmarked shelf or there are two")
    end
    if H.tinReturned then
        if H.tinGuardSeen then setPhase("finish",current) end
    elseif tool and not loan and not openerIn(actor:getInventory(),U) then
        finish(tool:getModData().LF_MealTinLoan==nil and "PASS" or "FAIL","loan_returned_after_load",
            "back on the shelf after "..(current-H.phaseStartedAt).."ms mark="..tostring(tool:getModData().LF_MealTinLoan))
        if H.tinGuardSeen then setPhase("finish",current) end
        H.tinReturned=true
    elseif current-H.phaseStartedAt>150000 then
        finish("FAIL","loan_returned_after_load","still out: "..tostring((U.actorState(actor).needs or {}).tinReturnReason))
    end
end

function Probe.step(H,current,check,result,setPhase)
    local SC,U=LivingFellows,LivingFellows.GameplayUtil
    if H.config.meal_tins_loan=="resume" or H.config.meal_tins_loan=="elsewhere" then return resumeLoan(H,current,result,setPhase,SC,U) end
    local function fail(name,why)
        result("FAIL",name,tostring(why))
        setPhase("finish",current)
    end
    if H.phase=="meal_tin_setup" then
        local fixture=selectStorage(SC,U,H.player)
        if not fixture then
            if current-H.phaseStartedAt>20000 then fail("meal_tin_fixture","no nearby usable marked storage") end
            return
        end
        H.mealTins=fixture
        -- At the default rate Living Fellows keeps a third of any rise in
        -- hunger, also of the values set here. The sandbox option turns that off.
        SC.Config.refreshSandbox({LivingFellows={CompanionNeedsRate=1}})
        for _,actor in ipairs(SC.Registry.living()) do SC.Actor.remove(actor) end
        local ticket,why=SC.Actor.beginSpawn(fixture.stand,{recruited=true,
            identity={forename="Robin",surname="Tester",gender="woman",outfit="Generic01"}})
        if not ticket then return fail("meal_tin_spawn",why) end
        fixture.ticket=ticket
        setPhase("meal_tin_spawn",current)
        return
    end

    local fixture=H.mealTins
    if H.phase=="meal_tin_spawn" then
        local actor,why=SC.Actor.pollSpawn(fixture.ticket)
        if not actor then
            if why~="spawn_pending" or current-H.phaseStartedAt>12000 then fail("meal_tin_spawn",why) end
            return
        end
        fixture.actor=actor
        SC.Commands.issue(SC.Registry.idOf(actor),"stay",nil,H.player)
        SC.BaseLife.active().storages={fixture.row}
        fixture.row.reserve,fixture.row.reserves=0,{}
        setPhase("meal_tin_prepare",current)
        return
    end

    local actor=fixture.actor
    -- The seed camp's own residents load in over the first seconds. They would
    -- use the same shelf, so the test resident must stay alone.
    for _,other in ipairs(SC.Registry.living()) do
        if other~=actor and not (H.tinGuard and other==H.tinGuard.actor) then SC.Actor.remove(other) end
    end
    if H.config.meal_tins_loan=="stage" and postGuard(H,current,result,setPhase,SC,U)~=true then return end
    local inv=actor:getInventory()
    local case=phases[fixture.case]
    if H.phase=="meal_tin_prepare" then
        if not case then setPhase("finish",current);return end
        local reset=SC.Needs.reset(actor)
        if reset~=true then
            if current-H.phaseStartedAt>10000 then fail(case.name,"could not release prior needs action") end
            return
        end
        SC.Navigation.cancel(actor,"meal_tin_fixture")
        clear(inv,SC,U)
        clear(fixture.container,SC,U)
        if case.knife and case.eat and not SC.NativeHabitActions.tinSurface(actor) then
            return fail(case.name,"fixture needs a reachable native craft surface near the marked shelf")
        end
        local source=(case.opener=="storage" or not case.eat and not case.knife) and fixture.container or inv
        fixture.tin=source:AddItem(case.tin)
        fixture.second=case.two and source:AddItem(case.tin) or nil
        fixture.openings,fixture.loans,fixture.wasOpening,fixture.wasOut=0,0,false,false
        fixture.tool=nil
        if case.opener then
            local destination=case.opener=="storage" and fixture.container or inv
            fixture.tool=destination:AddItem("Base.P38")
        elseif case.knife then
            fixture.tool=inv:AddItem("Base.KitchenKnife")
        end
        if not fixture.tin or not fixture.tool then return fail(case.name,"native fixture items unavailable") end
        fixture.source=fixture.tin:getContainer()
        fixture.opening,fixture.borrowed,fixture.lastReason=nil,nil,nil
        SC.Commands.issue(SC.Registry.idOf(actor),case.own and "base_duty" or "stay",nil,H.player)
        actor:getStats():set(CharacterStat.HUNGER,case.hunger)
        actor:getStats():set(CharacterStat.THIRST,0)
        actor:getStats():set(CharacterStat.FATIGUE,.2)
        setPhase("meal_tin_observe",current)
        return
    end

    if current-(fixture.nextAt or 0)<100 then return end
    fixture.nextAt=current
    local stats=actor:getStats()
    local runtime=U.actorState(actor)
    local why,_
    if case.own then
        -- Nobody drives here but Living Fellows: the companion is on camp duty
        -- and the probe only watches. The loop's own choice is in the trace.
        local n=runtime.needs or {}
        why=tostring(select(2,SC.NativeActions.needsStatus(actor))).."/"..tostring(n.foodTier)
            .."/"..tostring(n.tinCandidate~=nil).."/"..tostring(n.tinMeal~=nil)
    else
        _,why=SC.Needs.update(actor,H.player,runtime,{commands={recruited=true,order="base_duty",
            commandSerial=SC.Commands.effective(actor).commandSerial}})
    end
    if why~=fixture.lastReason then
        -- The result line is cut short, so the whole trace goes to console.txt.
        print("[MealTins] "..case.name.." "..(current-H.phaseStartedAt).."ms "..tostring(why)
            .." carried_tin="..tostring(inv:contains(fixture.tin)).." carried_tool="..tostring(inv:contains(fixture.tool))
            .." shelf_tin="..tostring(fixture.source:contains(fixture.tin))
            .." shelf_tool="..tostring(fixture.container:contains(fixture.tool))
            .." tin_free="..tostring(not SC.PersonalItems.isProtected(fixture.tin,actor,"needs_consume"))
            .." tool_free="..tostring(not SC.PersonalItems.isProtected(fixture.tool,actor,"needs_consume"))
            .." hunger="..string.format("%.3f",stats:get(CharacterStat.HUNGER))
            .." return_refused="..tostring((runtime.needs or {}).tinReturnReason))
        local n=runtime.needs or {}
        local now=U.nowMs()
        local assessed=SC.Needs.assess(actor,runtime)
        local record=SC.Registry.byId(U.idOf(actor))
        local loan=record and record.state and record.state.downtime and record.state.downtime.tinLoan
        print("[MealTins] due="..tostring(assessed.tinReturnDue).." loan="..tostring(loan and loan.itemId).."@"..tostring(loan and loan.sourceId).." hungry="..tostring(assessed.hungry)
            .." candidate="..tostring(n.tinCandidate~=nil).." meal="..tostring(n.tinMeal~=nil)
            .." returning="..tostring(n.tinReturn~=nil).." food_retry_in="..tostring(n.foodRetryAt and n.foodRetryAt-now)
            .." return_retry_in="..tostring(n.tinReturnRetryAt and n.tinReturnRetryAt-now)
            .." thirst="..tostring(assessed.thirst).." camp="..tostring(SC.BaseLife.isInside(actor)))
    end
    fixture.lastReason=why
    local active,kind=SC.NativeActions.needsStatus(actor)
    fixture.opening=fixture.opening or active and kind=="open_tin"
    fixture.borrowed=fixture.borrowed or inv:contains(fixture.tool)
    local opening,out=active==true and kind=="open_tin",inv:contains(fixture.tool)
    if opening and not fixture.wasOpening then fixture.openings=fixture.openings+1 end
    if out and not fixture.wasOut then fixture.loans=fixture.loans+1 end
    fixture.wasOpening,fixture.wasOut=opening,out
    if H.config.meal_tins_loan=="stage" and case.opener=="storage" and inv:contains(fixture.tool) then
        local record=SC.Registry.byId(U.idOf(actor))
        if not (record.state.downtime and record.state.downtime.tinLoan) then return end
        ModData.add(PROOF,{id=record.id,row=fixture.row.id,guard={id=H.tinGuard.id,side=H.tinGuard.side}})
        local saved,why=SC.Runtime.save()
        result(saved==true and "PASS" or "FAIL","loan_saved",saved==true and "saved while the opener was borrowed" or tostring(why))
        setPhase("finish",current)
        return
    end
    local present=fixture.source:contains(fixture.tin)
    local elapsed=current-H.phaseStartedAt
    if not case.eat and (not present or fixture.opening) then return fail(case.name,"sealed tin was disturbed") end
    local returned=case.opener~="storage" or fixture.borrowed and fixture.container:contains(fixture.tool)
    local eaten=fixture.opening and not inv:contains(fixture.tin) and not present
        and stats:get(CharacterStat.HUNGER)<case.hunger-.04
        and (not fixture.second or not inv:contains(fixture.second) and not fixture.source:contains(fixture.second))
    if case.eat and eaten and returned and not active or not case.eat and elapsed>=10000 then
        if case.two and (fixture.openings~=2 or fixture.loans~=1) then
            return fail(case.name,"openings="..fixture.openings.." loans="..fixture.loans.." instead of 2 and 1")
        end
        result("PASS",case.name,"hunger="..stats:get(CharacterStat.HUNGER)
            .." opening="..tostring(fixture.opening).." borrowed="..tostring(fixture.borrowed)
            .." returned="..tostring(returned).." openings="..fixture.openings.." loans="..fixture.loans)
        fixture.case=fixture.case+1
        setPhase("meal_tin_prepare",current)
    elseif elapsed>(case.two and 90000 or 45000) then
        fail(case.name,"timed out, last needs result="..tostring(fixture.lastReason)
            .." opening="..tostring(fixture.opening).." returned="..tostring(returned)
            .." facts: "..craftFacts(SC,U,fixture))
    end
end

SCRealSandboxHarnessProbes=SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCMealTinsProbe=Probe
return Probe
