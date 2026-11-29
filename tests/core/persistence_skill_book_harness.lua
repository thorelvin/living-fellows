-- SPDX-License-Identifier: MIT
-- Real captureRecord and applySkills keep a companion's skill-book multiplier,
-- which the game keeps only in the native XP that companions don't save.
local SC=LivingFellows
local F,T=SC.TestMedicalMedicines,SC.TestFixture
local checks=0
local function check(value,reason) checks=checks+1;assert(value,"skill-book persistence "..checks..": "..reason) end
local previousFactory,previousBridge=PerkFactory,SCBridge
local previousFromString,previousMax,previousNone=Perks.FromString,Perks.MAX,Perks.None
local function perk(name)
    return {getId=function() return name end,getType=function(self) return self end}
end
local axe,cooking=perk("Axe"),perk("Cooking")
local known={Axe=axe,Cooking=cooking}
local maximum,none=perk("MAX"),perk("None")
Perks.MAX,Perks.None=maximum,none
Perks.FromString=function(name) return known[name] or maximum end
PerkFactory={PerkList={axe,cooking}}
local function subject(points,infos,levels)
    local actor=F.actor(nil,{})
    actor.skillPoints=points or {};actor.skillLevels=levels or {};actor.skillInfos=infos or {}
    actor.multipliers={}
    function actor:getPerkList() return self.skillInfos end
    function actor:getPerkLevel(value) return self.skillLevels[value:getId()] or 0 end
    function actor:setPerkLevelDebug(value,level) self.skillLevels[value:getId()]=level end
    local xp={}
    function xp:getXP(value) return actor.skillPoints[value:getId()] or 0 end
    function xp:setXPToLevel(value,level) actor.skillPoints[value:getId()]=level*75 end
    function xp:AddXP(value,amount)
        local name=value:getId();actor.skillPoints[name]=(actor.skillPoints[name] or 0)+amount
    end
    function xp:addXpMultiplier(value,multiplier,minLevel,maxLevel)
        actor.multiplierCalls=(actor.multiplierCalls or 0)+1
        if actor.ignoreMultiplier then return end
        actor.multipliers[value:getId()]={multiplier,minLevel,maxLevel}
    end
    function xp:getMultiplier(value)
        local entry=actor.multipliers[value:getId()]
        return entry and entry[1] or 0
    end
    function actor:getXp() return xp end
    return actor,T.registry[actor.id]
end
-- The bridge reports flat groups of four: perk ID, multiplier, min, max.
local reported={}
SCBridge={readSkillMultipliers=function(actor,out)
    local facts=reported[actor] or {}
    for index,value in ipairs(facts) do out[index]=value end
    return math.floor(#facts/4)
end}
local function captured(actor,record)
    local saved,why=SC.Persistence.captureRecord(record)
    check(saved~=nil,"save capture accepts skill facts: "..tostring(why))
    return saved
end
local function entryFor(skills,id)
    for _,entry in ipairs(skills) do if entry.id==id then return entry end end
end
local diagnostics={}
SC.Diagnostics=SC.Diagnostics or {}
local previousReport=SC.Diagnostics.report
SC.Diagnostics.report=function(subsystem,key,message,detail)
    diagnostics[#diagnostics+1]={subsystem,key,message,detail}
    return #diagnostics
end

do
    -- A book read partway into a skill: the multiplier rides on its entry.
    local actor,record=subject({Axe=90},{{perk=axe}},{Axe=1})
    reported[actor]={"Axe",3,1,2}
    local saved=captured(actor,record)
    local entry=entryFor(saved.skills,"Axe")
    check(entry and entry.level==1 and entry.xp==90 and type(entry.multiplier)=="table"
            and entry.multiplier.value==3 and entry.multiplier.minLevel==1 and entry.multiplier.maxLevel==2,
        "a skill-book multiplier is saved with its level range on the skill's entry")
    local restored=subject({})
    check(SC.Persistence._applySkillsForTests(restored,saved.skills)
            and restored.skillPoints.Axe==90 and restored:getPerkLevel(axe)==1,
        "the saved XP and level restore as before")
    local book=restored.multipliers.Axe
    check(book and book[1]==3 and book[2]==1 and book[3]==2 and restored.multiplierCalls==1,
        "the skill-book multiplier is restored once with its exact range")
end
do
    -- A book read before the skill's first XP: no entry exists until the book adds one.
    local actor,record=subject({})
    reported[actor]={"Cooking",5,3,4}
    local saved=captured(actor,record)
    local entry=entryFor(saved.skills,"Cooking")
    check(#saved.skills==1 and entry and entry.level==0 and entry.xp==nil
            and entry.multiplier.value==5 and entry.multiplier.minLevel==3 and entry.multiplier.maxLevel==4,
        "a book read before any XP still saves its multiplier")
    local restored=subject({})
    check(SC.Persistence._applySkillsForTests(restored,saved.skills)
            and restored.multipliers.Cooking and restored.multipliers.Cooking[1]==5
            and restored:getPerkLevel(cooking)==0 and (restored.skillPoints.Cooking or 0)==0,
        "that multiplier restores without inventing XP or a level")
end
do
    -- Saves written before 0.27.108 carry no multiplier and load unchanged.
    diagnostics={}
    local restored=subject({})
    check(SC.Persistence._applySkillsForTests(restored,{{id="Axe",level=1,xp=80}})
            and restored.skillPoints.Axe==80 and restored.multiplierCalls==nil and #diagnostics==0,
        "an old skill entry without a multiplier restores as before")
end
do
    -- Malformed bridge facts are left out of the save.
    for _,facts in ipairs({
        {"Axe",0,1,2}, {"Axe",3,0.5,2}, {"Axe",3,4,2}, {"Axe",3,1,11}, {"Axe",-2,1,2},
        {"Axe",1/0,1,2}, {"Axe","3",1,2}, {"MAX",3,1,2}, {7,3,1,2},
    }) do
        local actor,record=subject({Axe=90},{{perk=axe}},{Axe=1})
        reported[actor]=facts
        local saved=captured(actor,record)
        check(#saved.skills==1 and saved.skills[1].multiplier==nil,
            "malformed skill-book facts are not saved: "..tostring(facts[1]).."/"..tostring(facts[2]))
    end
    local actor,record=subject({Axe=90},{{perk=axe}},{Axe=1})
    reported[actor]=nil
    SCBridge.readSkillMultipliers=function() return -1 end
    check(captured(actor,record).skills[1].multiplier==nil,"an unavailable bridge report saves no multiplier")
    SCBridge.readSkillMultipliers=nil
    check(captured(actor,record).skills[1].multiplier==nil,"an older bridge without the report still saves skills")
end
do
    -- A malformed or refused saved multiplier is dropped with a diagnostic;
    -- the rest of the companion still restores.
    for _,multiplier in ipairs({{value=0,minLevel=1,maxLevel=2},{value=3,minLevel=5,maxLevel=2},"3"}) do
        diagnostics={}
        local restored=subject({})
        local okay=SC.Persistence._applySkillsForTests(restored,
            {{id="Axe",level=1,xp=80,multiplier=multiplier}})
        check(okay and restored.skillPoints.Axe==80 and restored.multiplierCalls==nil
                and #diagnostics==1 and diagnostics[1][1]=="persistence" and diagnostics[1][4]=="Axe",
            "a malformed saved multiplier is dropped and reported without failing the restore")
    end
    diagnostics={}
    local restored=subject({})
    restored.ignoreMultiplier=true
    check(SC.Persistence._applySkillsForTests(restored,
            {{id="Axe",level=1,xp=80,multiplier={value=3,minLevel=1,maxLevel=2}}})
            and restored.multiplierCalls==1 and #diagnostics==1,
        "a native multiplier that does not read back is reported, not trusted")
end
SC.Diagnostics.report=previousReport
do
    local actor, record = subject({})
    function actor:getKnownRecipes()
        return { "MakeSnareTrap", "FishingWithBait", "MakeSnareTrap", "bad\nname" }
    end
    local saved = captured(actor, record)
    check(#saved.knownRecipes == 2 and saved.knownRecipes[1] == "MakeSnareTrap"
        and saved.knownRecipes[2] == "FishingWithBait", "save records only exact, valid, unique native recipe names")
    local restored, applied = subject({}), {}
    function restored:getKnownRecipes()
        return {
            contains = function(_, name)
                for _, known in ipairs(applied) do if known == name then return true end end
                return false
            end,
            add = function(_, name) applied[#applied + 1] = name end,
        }
    end
    check(SC.Persistence.applyKnownRecipes(restored, saved.knownRecipes)
        and applied[1] == "MakeSnareTrap" and applied[2] == "FishingWithBait", "native recipe names replay after restore")
    check(SC.Persistence.applyKnownRecipes(restored, saved.knownRecipes) and #applied == 2,
        "exact native knowledge restores idempotently")
    function restored:getKnownRecipes()
        return { contains = function() return false end, add = function() return true end }
    end
    check(not SC.Persistence.applyKnownRecipes(restored, saved.knownRecipes),
        "an acknowledged write without exact native knowledge readback fails restore")
    check(SC.Persistence.applyKnownRecipes({}, nil), "old saves need no native recipe list")
end
PerkFactory,SCBridge=previousFactory,previousBridge
Perks.FromString,Perks.MAX,Perks.None=previousFromString,previousMax,previousNone
SC_TEST_REPORT="SKILL_BOOK_PERSISTENCE_PASS checks="..checks
print(SC_TEST_REPORT)
