-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Prep = SC.PreparedPlaces
local Safety = SC.StorySiteSafety
local n, writes, mutations = 0, 0, 0
local function check(name, reason, ok, code)
    local want = reason == nil
    if ok ~= want or reason ~= code then error('FAIL='..name..' expected='..tostring(want)..'/'..tostring(reason)..' actual='..tostring(ok)..'/'..tostring(code),0) end
    n = n + 1
end
local function forbidden() mutations=mutations+1; error('mutation or loot access') end
local function native(list)
    list = list or {}
    function list:size() return #self end
    function list:get(index) return self[index+1] end
    list.add, list.remove = forbidden, forbidden
    return list
end
local function coord(x,y,z) return {x=x,y=y,z=z} end
local player, inside = {}, coord(10748,9414,1)
local def = {fully=true, visited=false, rooms=native(), setHasBeenVisited=forbidden, getTable=forbidden}
local levelReads = 0
for i=1,8 do
    def.rooms[i]={explored=false,level=i==8 and 1 or 0,
        getZ=function(self)levelReads=levelReads+1;return self.level end,
        isExplored=function(self)return self.explored end,setExplored=forbidden}
end
function def:getX() return 10744 end
function def:getX2() return 10754 end
function def:getY() return 9407 end
function def:getY2() return 9417 end
function def:isFullyStreamedIn() return self.fully end
local building = {toxic=false, getDef=function()return def end, isToxic=function(self)return self.toxic end}
def.alarmed=false
function def:isAlarmed() return self.alarmed end
function def:isHasBeenVisited() return self.visited end
function def:getRooms() return self.rooms end
local calls = 0
function def:containsXYZ(x,y,z)
    calls = calls+1
    return x==inside.x and y==inside.y and z==inside.z
end
local place = {id='10744:9407:10754:9417',def=def,anchor=coord(10749,9412,0)}
place.bounds = assert(SC.PlaceBuildings.bounds(place.id))
local stash = false
StashSystem = { isStashBuilding=function(d) assert(d==def);return stash end,
    doBuildingStash=forbidden, prepareBuildingStash=forbidden, visitedBuilding=forbidden }
local camp, protection, folk, groups = nil, nil, {}, {}
SC.BaseLife = {active=function() return camp end}
SC.PlaceProtection = {protects=function(id) return id==protection end}
SC.Oddballs = {placedDefinitions=function(ro) assert(ro==true);return folk end, placedWaiting=function()return true end}
SC.AddonGroups = {placedTemplates=function(ro) assert(ro==true);return groups end, placedWaiting=function()return true end}
local function start(rows)
    Prep.reset()
    Prep.bindHost({read=function() return rows end, write=function(data) writes=writes+1; return true end}, function()return true end)
    Prep.start()
end
local function saved(state, at, id)
    local held = state=='placed' or state=='found'
    return {version=1,owner='qa.check',stamp='113:1',state=state,
        order={name='test',place=id,things={{blood=1,at=at}}},
        receipts=held and {at} or {},reason=state=='failed' and 'home_burned' or nil}
end
local function admission(name, reason, prior)
    local ok,code,alarm=Safety.check(place,player,building,prior)
    check(name,reason,ok,code)
    if ok then check(name..'-state',nil,alarm==def.alarmed) end
    return alarm
end
local function reserve(name,state,at,id,reason)
    start({saved(state,at,id)})
    assert(Prep.status('qa.check','test')==state)
    admission(name,reason)
end
local function checkHouse()
    admission('unready','site_unsafe')
    start({})
    local clear=admission('clean')
    admission('still-clear',nil,clear)
    def.alarmed=true
    admission('new-alarm','site_alarm_changed',clear)
    local armed=admission('armed')
    admission('still-armed',nil,armed)
    def.alarmed=false;admission('disarmed','site_alarm_changed',armed)
    def.alarmed=nil;admission('alarm-unknown','site_unsafe');def.alarmed=false
    building.toxic=true;admission('toxic','site_toxic')
    building.toxic=nil;admission('toxic-unknown','site_unsafe');building.toxic=false
    local prev=building.getDef
    building.getDef=function()return {} end;admission('building-changed','home_unloaded');building.getDef=prev
    local read=Prep.reservesInterior
    Prep.reservesInterior=function()error('unexpected reader failure')end
    admission('reader-failed','site_unsafe');Prep.reservesInterior=read
    def.fully=false; admission('partial','home_unloaded'); def.fully=true
    def.visited=true; admission('visited','site_visited');def.visited=nil;admission('visit-unknown','site_unsafe');def.visited=false
    def.rooms[8].explored=true;admission('last-room','site_explored');def.rooms[8].explored=nil;admission('room-unknown','home_unloaded');def.rooms[8].explored=false
    stash=true;admission('stash','site_stash');stash=nil;admission('stash-unknown','site_unsafe');stash=false
    camp={core=inside,radius=1};admission('camp','site_claimed');camp=nil
    protection=place.id;admission('protected','site_claimed');protection=nil
    folk={{id='qa.folk:keeper',placed=inside}};admission('folk','site_claimed');folk={}
    groups={{owner='qa.family',placed=inside}};admission('groups','site_claimed');groups={}
    local marker = coord(10748,9417,0)
    reserve('whole-building','pending',marker,place.id,'site_claimed')
    reserve('other-order','placed',inside,'12100:9410:12110:9420','site_claimed')
    calls=0
    reserve('south-outside','pending',marker)
    reserve('east-outside','pending',coord(10754,9413,0))
    assert(calls==0,'outside points called containsXYZ')
    reserve('other-floor','pending',coord(inside.x,inside.y,0))
    reserve('empty-corner','pending',coord(10744,9407,1))
    reserve('found','found',inside)
    local other = saved('pending',marker)
    other.order.name = 'adjacent'
    start({saved('found',inside), other})
    assert(Prep.status('qa.check','test')=='found' and Prep.status('qa.check','adjacent')=='pending')
    admission('found-with-live-order')
    reserve('failed','failed',inside)
    start({})
    admission('before-late')
    assert(Prep.prepare('qa.late',{name='clue',things={{at=marker,blood=1},{at=inside,blood=2}}}))
    assert(not Prep.reserves(place.id))
    admission('late-at','site_claimed')
    local method=def.containsXYZ
    def.containsXYZ=nil;admission('unknown-at','site_unsafe');def.containsXYZ=method
    local reader=Prep.reservesInterior;Prep.reservesInterior=nil
    admission('fallback-holds','site_unsafe');start({});admission('fallback-clean');Prep.reservesInterior=reader
    assert(writes==1,'unexpected save')
    admission('clean-again')
end
-- The full queue is 128 orders, 32 per owner, 16 points per order.
local function queue(count, point)
    local rows = {}
    for i=1,count do
        local row=saved('pending',inside)
        row.owner='qa.owner'..math.ceil(i/32)
        row.order.name='point'..i
        for j=1,16 do row.order.things[j]={blood=1,at=point((i-1)*16+j)} end
        rows[i]=row
    end
    start(rows)
    for _,row in ipairs(rows) do assert(Prep.status(row.owner,row.order.name)=='pending') end
end
local function ground(i)
    return coord(10744+i%10,9407+math.floor(i/10),0)
end
local function probe(name,reason,expected)
    calls=0
    admission(name,reason)
    check(name..'-probes',nil,calls==expected)
end
local function checkBounds()
    levelReads=0
    probe('no-preps',nil,0)
    check('no-floor-work',nil,levelReads==0)
    queue(128,function()return coord(inside.x,inside.y,0)end)
    probe('all-duplicates',nil,1)
    probe('fresh-read',nil,1)
    queue(128,function(i)
        if i==2048 then return inside end
        return coord(inside.x,inside.y,0)
    end)
    probe('last-level','site_claimed',2)
    def.rooms[8].level=nil
    probe('unknown-level','home_unloaded',0)
    def.rooms[8].level=1
    queue(128,function(i)
        local p=ground((i-1)%100)
        p.z=2+math.floor((i-1)/100)
        return p
    end)
    probe('no-such-level',nil,0)
    calls=0
    local hit,reason=Prep.reservesInterior(def)
    check('unknown-floors',nil,hit==nil and reason=='site_claim_probe_limit' and calls==64)
    queue(128,function(i)return ground((i-1)%64)end)
    probe('exact-64',nil,64)
    queue(4,function(i)
        if i==64 then return inside end
        return ground(i-1)
    end)
    probe('hit-64','site_claimed',64)
    queue(5,function(i)
        if i==65 then return inside end
        return ground((i-1)%64)
    end)
    probe('hit-65','site_claim_probe_limit',64)
    queue(5,function(i)return ground(i-1)end)
    probe('miss-65','site_claim_probe_limit',64)
    def.rooms[1].level,def.rooms[2].level=-32,31
    queue(1,function(i)
        if i%2==0 then return coord(10744,9407,31) end
        return coord(10744,9408,-32)
    end)
    probe('edge-levels',nil,2)
    def.rooms[1].level,def.rooms[2].level=0,0
    start({})
    probe('after-release',nil,0)
    assert(writes==1 and mutations==0)
end
IsoDirections = {N=1,W=2,S=3,E=4}
IsoFlagType = {burntOut='burntOut',burning='burning'}
local cell,tiles={},{}
local function key(x,y,z) return x..':'..y..':'..z end
function cell:getGridSquare(x,y,z) return tiles[key(x,y,z)] end
local function tile(x,y,z,building)
    local t={chunk={},fire=false,burn=false,burning=false,blood=false,moving=native(),static=native(),objects=native(),
        getX=function()return x end,getY=function()return y end,getZ=function()return z end,
        getBuildingDef=function()return building end,getCell=function()return cell end,
        getChunk=function(self)return self.chunk end,
        haveFire=function(self)return self.fire end,haveBlood=function(self)return self.blood end,
        has=function(self,flag)if flag=='burning' then return self.burning end return self.burn end,
        getMovingObjects=function(self)return self.moving end,getObjects=function(self)return self.objects end,
        getStaticMovingObjects=function(self)return self.static end,getModData=forbidden, setExplored=forbidden}
    tiles[key(x,y,z)]=t
    return t
end
local function item(class, blocked, north, dir)
    return {__class=class,getContainer=forbidden,getModData=forbidden,getItems=forbidden,
        isBarricaded=blocked~=nil and function()return blocked end or nil,
        isNorth=function()return north end,getDir=function()return dir end}
end
local function checkTile()
    local x,y,z=inside.x,inside.y,inside.z
    local square=tile(x,y,z,def)
    local function assess(name,code) check(name,code,Safety.square(square,player,place)) end
    assess('upper-no-chunk','home_unloaded')
    tile(x+1,y,0)
    local lower=tile(x,y+1,0)
    assess('upper-air')
    lower.chunk=nil;assess('upper-stale-chunk','home_unloaded')
    tiles[key(x+1,y,0)]=nil
    square=tile(x,y,0,def)
    assess('missing-edge','home_unloaded')
    local east, south=tile(x+1,y,0),tile(x,y+1,0)
    local shelf=item('IsoObject')
    square.objects=native({shelf,item('IsoWindow',false,true)})
    assess('ordinary')
    local old=square.getBuildingDef
    square.getBuildingDef=function()return {} end;assess('other-building','home_unloaded');square.getBuildingDef=old
    square.chunk=nil;assess('ground-gone','home_unloaded');square.chunk={}
    east.chunk=nil;assess('east-gone','home_unloaded');east.chunk={}
    local outer=south.getBuildingDef
    south.getBuildingDef=nil;assess('outer-read-failed','home_unloaded');south.getBuildingDef=outer
    local getCellSquare=cell.getGridSquare
    cell.getGridSquare=nil;assess('cell-read-failed','home_unloaded');cell.getGridSquare=getCellSquare
    local original=instanceof
    instanceof=function()error('unavailable')end
    assess('type-check-failed','site_unsafe');instanceof=original
    local list=square.objects
    square.objects=nil;assess('objects-unknown','site_unsafe');square.objects=list
    local groups=square.static
    square.static=nil;assess('static-unknown','site_unsafe');square.static=groups
    square.fire=nil;assess('fire-unknown','site_unsafe');square.fire=false
    square.burn=nil;assess('burn-unknown','site_unsafe');square.burn=false
    square.burning=true;assess('burning','site_fire');square.burning=false
    square.blood=nil;assess('blood-unknown','site_unsafe');square.blood=false
    square.objects=native({item('IsoDoor')});assess('door-unknown','site_unsafe');square.objects=list
    square.moving=native({player});assess('player')
    square.moving=native({player,item('IsoZombie')});assess('second-mover','site_occupied')
    square.moving=native({item('IsoPlayer')});assess('not-player','site_occupied')
    square.moving=nil;assess('movers-unknown','site_unsafe')
    square.moving=native()
    square.static=native({item('IsoDeadBody')});assess('remains','site_remains')
    square.static=native({item('IsoZombie')});assess('static-occupant','site_occupied')
    square.static=native()
    square.fire=true;assess('fire','site_fire');square.fire=false
    square.burn=true;assess('burn','site_fire');square.burn=false
    square.blood=true;assess('blood','site_special');square.blood=false
    square.objects=native({shelf,item('IsoFire')});assess('fire-object','site_fire')
    square.objects=native({shelf,item('IsoTrap')});assess('trap','site_unsafe')
    square.objects=native({shelf,item('IsoBarricade')});assess('inside-panel','site_barricaded')
    square.objects=native({shelf,item('IsoThumpable',true,false)});assess('west-door','site_barricaded')
    square.objects=native({shelf,item('IsoWindowFrame',true,true)});assess('north-frame','site_barricaded')
    square.objects=native({shelf})
    east.objects=native({item('IsoWindow',true,false)});assess('east-window','site_barricaded')
    east.objects=native({item('IsoWindow',true,true)});assess('east-other-edge')
    south.objects=native({item('IsoDoor',true,true)});assess('south-door','site_barricaded')
    south.objects=native({item('IsoDoor',true,false)});assess('south-other-edge')
    south.objects=native({item('IsoBarricade',nil,nil,IsoDirections.N)});assess('south-panel','site_barricaded')
    south.objects=native({item('IsoBarricade',nil,nil,IsoDirections.S)});assess('south-other-panel')
    for i=1,64 do square.objects[i]=shelf end
    assess('limit');square.objects[65]=shelf;assess('oversize','site_unsafe')
    square.objects=native({shelf});assess('restored')
    assert(square.objects[1]==shelf and #square.objects==1 and mutations==0)
end
checkHouse()
checkBounds()
checkTile()
SC_TEST_REPORT = 'STORY_SITE_SAFETY_PASS checks='..n..' writes_for_preparation='..writes..' mutations='..mutations
