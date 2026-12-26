-- SPDX-License-Identifier: MIT
-- Disposable camp clone. Only fixture inputs are created or cleared here.
local Probe={}
local phases={
    {name="borrow_and_return",tin="Base.TinnedBeans",hunger=.76,opener="storage",eat=true},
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

function Probe.step(H,current,check,result,setPhase)
    local SC,U=LivingFellows,LivingFellows.GameplayUtil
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
        if other~=actor then SC.Actor.remove(other) end
    end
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
    local _,why=SC.Needs.update(actor,H.player,runtime,{commands={recruited=true,order="base_duty",
        commandSerial=SC.Commands.effective(actor).commandSerial}})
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
    local present=fixture.source:contains(fixture.tin)
    local elapsed=current-H.phaseStartedAt
    if not case.eat and (not present or fixture.opening) then return fail(case.name,"sealed tin was disturbed") end
    local returned=case.opener~="storage" or fixture.borrowed and fixture.container:contains(fixture.tool)
    local eaten=fixture.opening and not inv:contains(fixture.tin) and not present
        and stats:get(CharacterStat.HUNGER)<case.hunger-.04
    if case.eat and eaten and returned and not active or not case.eat and elapsed>=10000 then
        result("PASS",case.name,"hunger="..stats:get(CharacterStat.HUNGER)
            .." opening="..tostring(fixture.opening).." borrowed="..tostring(fixture.borrowed)
            .." returned="..tostring(returned))
        fixture.case=fixture.case+1
        setPhase("meal_tin_prepare",current)
    elseif elapsed>45000 then
        fail(case.name,"timed out, last needs result="..tostring(fixture.lastReason)
            .." opening="..tostring(fixture.opening).." returned="..tostring(returned)
            .." facts: "..craftFacts(SC,U,fixture))
    end
end

SCRealSandboxHarnessProbes=SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCMealTinsProbe=Probe
return Probe
