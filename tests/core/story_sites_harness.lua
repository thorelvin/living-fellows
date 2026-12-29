-- SPDX-License-Identifier: MIT
-- A two-storey home. The bed room and hall are divided by one doorway.
-- Only the named room on the upper floor has permission to receive people.
local SC=LivingFellows
local checks, current = 0, 'none'
local function check(v,label)
    if not v then assert(false, 'check failed '..current..' '..label) end
    checks=checks+1
end
local function constant(v) return function() return v end end
local function list()
    local a={}
    function a:size() return #self end
    function a:get(i) return self[i+1] end
    return a
end
local function readOnly(world)
    return function() world.writes=world.writes+1; assert(false,'writer called') end
end
local function key(x,y,z)return x..':'..y..':'..z end
local function point(p)return key(p.x,p.y,p.z) end
local world
local function fresh(west)
    local w={ tiles={}, checks=0, visits={}, writes=0, player={}, clock=0, delta=0 }
    world=w
    function getTimestampMs() w.clock=w.clock+w.delta; return w.clock end
    local B={}; w.def=B
    local rooms=list()
    local function pos(x,y)
        if west then return y,x end
        return x,y
    end
    local bx,by=pos(7,8)
    B.getX=constant(100); B.getY=constant(200); B.getX2=constant(100+bx); B.getY2=constant(200+by)
    B.getRooms=constant(rooms); B.getMinLevel=constant(0); B.getMaxLevel=constant(1)
    B.setHasBeenVisited=readOnly(w)
    function B:isFullyStreamedIn() w.checks=w.checks+1; return true end
    function B:isHasBeenVisited() return false end
    function B:isAlarmed() return w.alarm==true end
    local building={getDef=constant(B),isToxic=constant(false)}; w.building=building
    local grid={getBuildingAt=function(self,x,y,z) return B end}
    function getWorld() return {getMetaGrid=constant(grid)} end
    local function room(x,y,width,height,z,name)
        local xx,yy=pos(x,y)
        local ww,hh=pos(width,height)
        local rect={getX=constant(xx+100),getY=constant(yy+200),getW=constant(ww),getH=constant(hh)}
        local def={getName=constant(name),getRects=constant({rect}),getZ=constant(z),setExplored=readOnly(w),isExplored=constant(false)}
        rooms[#rooms+1]=def
        return {getName=constant(name),getRoomDef=constant(def),getBuilding=constant(building)}
    end
    local ground=room(0,0,7,8,0,'livingroom')
    local hall=room(0,0,4,8,1,'hall')
    local bed=room(4,0,3,8,1,'bedroom')
    w.bed,w.hall=bed,hall
    local cell={getGridSquare=function(self,x,y,z) return w.tiles[key(x,y,z)] end}
    function getCell() return cell end
    function w.tile(x,y,z)
        local xx,yy=pos(x,y)
        return w.tiles[key(xx+100,yy+200,z)]
    end
    local function door()
        return {
           IsOpen=function(self)return self.open==true end,
           isLocked=function(self)return self.locked==true end,
           isBarricaded=function(self)return self.board==true end,
           isObstructed=function(self)return self.jammed==true end,
           isLockedByKey=function(self)return self.byKey==true end,
           hasModData=function(self)return self.data~=nil end,
           getModData=function(self) if self.data then return self.data end; return readOnly(w)() end,
           getProperties=function(self) return {has=function(_,name) return name=="GarageDoor" and self.garage==true or name=="forceLocked" and self.force==true end} end,
           ToggleDoor=readOnly(w), setOpen=readOnly(w),
        }
    end
    w.outside,w.inside=door(),door()
    for z=0,1 do for x=-4,11 do for y=-4,12 do
        local xx,yy=pos(x,y)
        local inside=x>=0 and x<7 and y>=0 and y<8
        local sq={
           x=xx+100,y=yy+200,z=z, relX=x,relY=y, move=list(), objects=list(),
           room=inside and (z==0 and ground or x<4 and hall or bed) or nil,
           building=inside and building or nil, air=(z==1 and (not inside or x==3 and y>=3 and y<=5)),
           tread=(z==0 and x==3 and y>=3 and y<=5),
           getCell=constant(cell),getChunk=constant({}),getVehicleContainer=constant(nil),
           isSolidTrans=constant(false), getSpecialObjects=constant(list()),
           setExplored=readOnly(w),AddTileObject=readOnly(w),RemoveTileObject=readOnly(w),
        }
        w.tiles[point(sq)]=sq
        function sq:getBuildingDef() return self.building and self.building:getDef() end
        function sq:getX() return self.x end
        function sq:getY() return self.y end
        function sq:getZ() return self.z end
        function sq:haveFire() w.visits[point(self)]=true; return false end
        function sq:haveBlood() return false end
        function sq:has(flag) return false end
        function sq:getStaticMovingObjects() return {} end
        function sq:getRoom() return self.room end
        function sq:getBuilding() return self.building end
        function sq:isOutside() return not self.building end
        function sq:getObjects() return self.objects end
        function sq:getMovingObjects() return self.move end
        function sq:isSolid() return self.solid==true end
        function sq:TreatAsSolidFloor() return not self.air end
        function sq:isFree() return not self.solid and #self.move==0 end
        function sq:isSafeToSpawn() return not self.unsafe end
        function sq:HasStairs() return self.tread end
        function sq:HasStairsNorth() return self.tread and not west end
        function sq:HasStairsWest() return self.tread and west==true end
        function sq:HasStairTopNorth() return self:HasStairsNorth() and self.relY==3 end
        function sq:HasStairTopWest() return self:HasStairsWest() and self.relY==3 end
        function sq:isSameStaircase(ax,ay,az)
            local q=cell:getGridSquare(ax,ay,az); return q and q.tread and not q.different
        end
        function sq:getDoorTo(other)
            if self.z==0 and self.relX==3 and other.relX==3 and self.relY+other.relY==15 then return w.outside end
            if self.z==1 and self.relY==2 and other.relY==2 and self.relX+other.relX==7 then return w.inside end
        end
        function sq:isBlockedTo(other)
            local d=self:getDoorTo(other)
            if d and d.open then return self.leaf==true end
            if self.relY>=8 and other.relY>=8 then return self.wall or other.wall or false end
            return self.room~=other.room or self.wall or other.wall or false
        end
    end end end
    local a=w.tile(5,3,1)
    w.site={building='100:200:'..(100+bx)..':'..(200+by),room='bedroom',at={x=a.x,y=a.y,z=a.z}}
    function w.furniture(x,y,z)
        local tile=w.tile(x,y,z)
        tile.objects[#tile.objects+1]={getSurfaceOffset=constant(20),getContainer=constant(nil)}
    end
    return w
end
-- The campaign claims are supplied by the existing reservation service.
-- The actual safety, topology, spawn and location checks run together.
IsoFlagType = { burning = "burning", burntOut = "burntOut" }
StashSystem = { isStashBuilding = function(def) assert(def==world.def); return false end }
SC.Factions = { authoredHouseBlocked = function(place) assert(place.id==world.site.building) end }
SC.PlacedSites = { reserves = function(bounds,owner,readOnly)
    assert(bounds.x1==100 and not owner and readOnly)
    return world.conflict==true
end }
SC.PreparedPlaces = { hasOrders=constant(false), reservesInterior = function(def) assert(def==world.def); return false end }

local function run(w,count,change)
    local S=SC.StorySites
    local job,reason=S.start(w.site,count or 2,w.player)
    if not job then return nil,reason end
    local seen={}
    for n=1,1800 do
        local phase=job.phase
        if change and not seen[phase] then seen[phase]=true;change(phase,w,job) end
        local ready,result=S.step(job)
        if ready~=nil then
            assert(w.writes==0,'side effects')
            if not ready then return nil,result end
            return result,nil,job,n
        end
    end
    assert(false,'scan did not finish')
end
-- The western bedroom door belongs to its room square, the southern exit
-- belongs to its exterior. Transposing the floor plan gives north and east.
local function latched(w,west)
    w.player.__class='IsoPlayer'
    w.inside.__class,w.outside.__class='IsoDoor','IsoDoor'
    w.inside.getSquare=constant(w.tile(4,2,1))
    w.outside.getSquare=constant(w.tile(3,8,0))
    w.inside.getNorth=constant(west==true)
    w.outside.getNorth=constant(not west)
    w.inside.locked,w.outside.locked=true,true
end
local function openFrames(w,west)
    latched(w,west)
    w.inside.open,w.outside.open=true,true
    w.inside.byKey,w.outside.byKey=true,true
end
local function porch(w,west)
    openFrames(w,west)
    w.porch=w.tile(3,8,0)
    w.last=w.tile(3,9,0)
    w.porch.isOutside=constant(false)
end
local function fillSquare(w,x,y,z,chair)
    local list=w.tile(x,y,z).objects
    for i=1,32 do list[i]={} end
    if chair then w.furniture(x,y,z) end
end
do
    local function yes(name,west,count,change)
        current=name
        local w=fresh(west)
        if change then change(w) end
        local plan,why,job,n=run(w,count)
        check(plan~=nil,'full route '..tostring(why))
        check(#plan.people==count-1,'number')
        local seen={}
        local function confirm(p)
            check(not seen[point(p)] and w.tiles[point(p)].room==w.bed,'same actual room')
            seen[point(p)]=true
        end
        confirm(plan.player)
        for _,p in ipairs(plan.people) do confirm(p) end
        confirm(plan.spare)
        if count>=2 then check(math.abs(plan.people[1].x-plan.player.x)+math.abs(plan.people[1].y-plan.player.y)==1,'adjacent first person') end
        check(point(plan.exit)==point(w.tile(3,7,0)) and point(plan.outside)==point(w.last or w.tile(3,8,0)),'exterior')
        check(w.porch and plan.porch and point(w.porch)==point(plan.porch) or not w.porch and not plan.porch,'porch')
        check(#plan.stairs==1 and point(plan.stairs[1].landing)==point(w.tile(3,2,1)) and point(plan.stairs[1].exit)==point(w.tile(3,6,0)),'two landings')
        check(w.checks>=2,'check again')
        for z=0,1 do for x=0,6 do for y=0,7 do
            assert(w.visits[point(w.tile(x,y,z))],'missed room')
        end end end
        check(w.writes==0,'no effects')
        if w.player.__class then check(w.inside.locked and w.outside.locked,'latched doors unchanged') end
        check(n>20 and n<1800,'bounded steps')
        check(SC.StorySites.step(job)==false,'no replay')
        return n
    end
    yes('armed',false,2,function(w) w.alarm=true end)
    yes('north',false,2);yes('west',true,5);yes('solo',false,1)
    yes('west south latches',false,2,function(w) latched(w,false) end)
    yes('north east latches',true,2,function(w) latched(w,true) end)
    yes('open west south',false,2,function(w) openFrames(w,false) end)
    yes('open north east',true,2,function(w) openFrames(w,true) end)
    yes('direct south porch',false,2,function(w) porch(w,false) end)
    yes('direct east porch',true,2,function(w) porch(w,true) end)
    yes('32 harmless',false,2,function(w)
        fillSquare(w,3,2,1)
        fillSquare(w,3,5,0)
        fillSquare(w,3,8,0)
    end)
    local n=yes('time',false,2,function(w)w.delta=1 end)
    check(n>200,'timer yield')
    yes('alternative',false,2,function(w)w.furniture(5,3,1) end)
    local function no(name,expected,change,late)
        current=name
        local w=fresh()
        if change then change(w) end
        if late then w.delta=1 end
        local failed,reason=run(w,2,late)
        check(not failed and reason==expected,'wanted '..expected..' got '..tostring(reason))
    end
    local blocked,full,unloaded,wrong='home_inaccessible','home_no_clear_square','home_unloaded','home_not_a_house'
    no('invalid floor',wrong,function(w)w.site.at.z=-1 end)
    no('wrong room',wrong,function(w)w.site.room='kitchen' end)
    no('wrong floor',wrong,function(w)w.site.at.z=0 end)
    no('outside',wrong,function(w)w.site.at.y=208 end)
    no('foreign',wrong,function(w)w.tile(5,3,1).building={getDef=constant({})} end)
    no('room swap',wrong,function(w)w.tile(4,3,1).room=w.hall end)
    no('inactive room',unloaded,function(w)w.tile(0,0,1).getChunk=constant(nil) end)
    no('missing corner',unloaded,function(w)w.tiles['108:200:0']=nil end)
    no('missing room',unloaded,function(w)w.tiles['100:200:1']=nil end)
    no('claimed', 'site_claimed',function(w)w.conflict=true end)
    no('away occupied','site_occupied',function(w)w.tile(0,1,0).move[1]={} end)
    no('missing exit',blocked,function(w) w.outside=nil end)
    no('locked exit',blocked,function(w) w.outside.locked=true end)
    no('keyed',blocked,function(w) w.outside.byKey=true end)
    no('blocked door',blocked,function(w)w.inside.jammed=true end)
    no('inside lock',blocked,function(w)w.inside.data={CustomLock=true} end)
    no('sealed',blocked,function(w)w.inside.board=true end)
    no('forced lock',blocked,function(w)w.inside.force=true end)
    no('missing northwest approach',unloaded,function(w)w.tiles['99:199:0']=nil end)
    no('missing exterior',unloaded,function(w)w.tiles['103:208:0']=nil end)
    no('missing west',unloaded,function(w)w.tiles['99:202:0']=nil end)
    local function covered(name,change)
        no(name,blocked,function(w) porch(w,false);change(w) end)
    end
    covered('covered twice',function(w)w.last.isOutside=constant(false) end)
    covered('porch room',function(w)w.porch.room=w.bed end)
    covered('porch building',function(w)w.porch.building=w.building end)
    covered('porch locked',function(w)w.outside.open=false end)
    covered('porch wall',function(w)w.porch.wall=true end)
    covered('porch one way',function(w)w.last.isBlockedTo=constant(true) end)
    covered('porch obstacle',function(w)w.furniture(3,8,0) end)
    covered('outside obstacle',function(w)w.furniture(3,9,0) end)
    covered('porch glass',function(w)w.porch.getBrokenGlass=constant({}) end)
    covered('outside fire',function(w)w.last.haveFire=constant(true) end)
    covered('porch occupied',function(w)w.porch.move[1]={};w.porch.isFree=constant(true) end)
    covered('outside remains',function(w)w.last.getStaticMovingObjects=constant({{}}) end)
    covered('outside hazard',function(w)w.last.haveBlood=constant(true) end)
    covered('porch burned',function(w)w.porch.has=function(self,flag)return flag=='burntOut' end end)
    no('partial porch',unloaded,function(w)porch(w,false);w.tiles[point(w.last)]=nil end)
    no('late porch',blocked,function(w)porch(w,false)end,function(phase,w)if phase=='verify' then w.last.wall=true end end)
    local function refused(name,change)
        no(name,blocked,function(w) latched(w,false);change(w) end)
    end
    refused('latched keyed',function(w)w.outside.byKey=true end)
    refused('latched unknown key',function(w)w.inside.isLockedByKey=nil end)
    refused('latched custom',function(w)w.inside.data={CustomLock=true} end)
    refused('latched barricade',function(w)w.inside.board=true end)
    refused('latched forced',function(w)w.outside.force=true end)
    refused('latched garage',function(w)w.outside.garage=true end)
    refused('latched jammed',function(w)w.inside.jammed=true end)
    refused('latched unknown block',function(w)w.inside.isObstructed=nil end)
    refused('latched padlock',function(w)w.inside.isLockedByPadlock=constant(true) end)
    refused('latched code',function(w)w.outside.getLockedByCode=constant(1234) end)
    refused('latched permanent',function(w)w.inside.isPermaLocked=constant(true) end)
    refused('latched no axis',function(w)w.inside.getNorth=nil end)
    refused('latched wrong axis',function(w)w.outside.getNorth=constant(false) end)
    refused('latched owner',function(w)w.inside.getSquare=constant(w.tile(0,0,0)) end)
    refused('latched thumpable',function(w)w.outside.__class='IsoThumpable' end)
    refused('latched nonplayer',function(w)w.player.__class='IsoGameCharacter' end)
    refused('latched unknown properties',function(w)w.inside.getProperties=constant(nil) end)
    refused('latched unknown data',function(w)w.inside.hasModData=nil end)
    local function sealed(name,change)
        no(name,blocked,function(w) openFrames(w,false);change(w) end)
    end
    sealed('open exit blocked',function(w)w.tile(3,7,0).leaf=true end)
    sealed('open return blocked',function(w)w.tile(3,8,0).leaf=true end)
    sealed('open room blocked',function(w)w.tile(4,2,1).leaf=true end)
    sealed('open room back blocked',function(w)w.tile(3,2,1).leaf=true end)
    sealed('open changed frame',function(w)w.tile(3,8,0).getDoorTo=constant({open=true}) end)
    sealed('open leaf beside frame',function(w)w.inside.getNorth=constant(true) end)
    sealed('open barricaded',function(w)w.outside.board=true end)
    sealed('open custom',function(w)w.inside.data={CustomLock=true} end)
    sealed('open keyed shut',function(w)w.inside.open=false end)
    sealed('open unknown clearance',function(w)w.tile(3,8,0).isBlockedTo=nil end)
    no('late keyed close',blocked,function(w)openFrames(w,false) end,function(phase,w)if phase=='verify' then w.inside.open=false end end)
    no('landing',blocked,function(w)w.furniture(3,2,1) end)
    no('lower stand',blocked,function(w)w.furniture(3,6,0) end)
    no('outside glass',blocked,function(w)w.tile(3,8,0).getBrokenGlass=constant({}) end)
    no('glass on landing',blocked,function(w)w.tile(3,2,1).getBrokenGlass=constant({}) end)
    no('glass on stairs',blocked,function(w)w.tile(3,5,0).getBrokenGlass=constant({}) end)
    no('stairs obstruction',blocked,function(w)w.furniture(3,5,0) end)
    no('33rd landing chair',blocked,function(w)fillSquare(w,3,2,1,true) end)
    no('33rd stair chair',blocked,function(w)fillSquare(w,3,5,0,true) end)
    no('33rd road chair',blocked,function(w)fillSquare(w,3,8,0,true) end)
    no('burning exit',blocked,function(w)w.tile(3,7,0).getFire=constant({}) end)
    no('split column',blocked,function(w)w.tile(3,3,0).HasStairTopNorth=constant(false);w.tile(3,3,0).HasStairTopWest=constant(true)end)
    no('wrong direction',blocked,function(w)w.tile(3,3,0).HasStairTopNorth=constant(false)end)
    no('unrelated',blocked,function(w)w.tile(3,4,0).different=true end)
    no('missing tread',blocked,function(w)w.tile(3,4,0).tread=false end)
    no('misaligned',blocked,function(w)w.tile(3,4,0).HasStairsNorth=constant(false)end)
    no('blocked tread',blocked,function(w)w.tile(3,4,0).wall=true end)
    no('blocked lip',blocked,function(w)w.tile(3,3,1).wall=true end)
    no('no spare',full,function(w)
        for x=4,6 do for y=0,7 do w.tile(x,y,1).unsafe=(x~=4 or y<2 or y>3) end end
    end)
    no('no arrival footprint',full,function(w)
        for y=-1,8 do w.tiles[key(107,200+y,1)]=nil end
    end)
    no('after survey','site_occupied',nil,function(phase,w)if phase=='doors' then w.tile(0,1,0).move[1]={} end end)
    no('late glass',blocked,nil,function(phase,w)if phase=='verify' then w.tile(3,6,0).getBrokenGlass=constant({}) end end)
    no('alarm changed','site_alarm_changed',nil,function(phase,w)if phase=='doors' then w.alarm=true end end)
    no('late claim','site_claimed',nil,function(phase,w)if phase=='confirm' then w.conflict=true end end)
    no('late door',blocked,nil,function(phase,w)if phase=='verify' then w.outside.locked=true end end)
    no('late stairs',blocked,nil,function(phase,w)if phase=='verify' then w.tile(3,5,0).different=true end end)
    no('late loss',unloaded,nil,function(phase,w,job)if phase=='confirm' then w.tiles[point(job.plan.spare)]=nil end end)
    no('late new occupant','site_occupied',nil,function(phase,w,job) if phase=='confirm' then job.batch[2].square.move[1]={} end end)
    no('late arrival radius',full,nil,function(phase,w)if phase=='confirm' then for y=-1,8 do w.tiles[key(107,200+y,1)]=nil end end end)
end
print("STORY_SITES_PASS checks=" .. checks)
