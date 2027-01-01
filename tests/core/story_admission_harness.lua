-- SPDX-License-Identifier: MIT
-- Only the player, map and clock are simulated. A render frame may yield
-- while paused, and the next world starts with the previous save marker.
local SC, A = LivingFellows, LivingFellows.StoryAdmission
local TRIP = "LivingFellowsStoryStart"
local checks, w = 0
local function check(v, message)
    if not v then error("story admission: " .. message) end
    checks = checks + 1
end
local function yes() return true end
local function no() return false end
local function absent() return nil end
local function point(x,y,z) return { x=x, y=y, z=z or 0 } end
local function key(p) return math.floor(p.x) .. ":" .. math.floor(p.y) .. ":" .. p.z end
local function same(p,q) return p.x==q.x and p.y==q.y and p.z==q.z end
local origin, road, post = point(120.5, 112.5), point(900, 920), point(902, 901, 1)
local entry = { id="test.house:start", site={ at=post, room="bedroom", approach=road, building="house", label="Home" }, people={{}} }
local function getX(p) return p.x end
local function getY(p) return p.y end
local function getZ(p) return p.z end
local function emptyList()
    return { size=function() return 0 end, get=absent }
end
local function grid(x,y,z)
    local at=point(x,y,z)
    if w.missing and at.x==w.missing or not w.loaded and x>500 and key(at)~=key(road) then return nil end
    if w.tiles[key(at)] then return w.tiles[key(at)] end
    local s=at
    w.tiles[key(at)]=s
    s.getX, s.getY, s.getZ=getX,getY,getZ
    s.getChunk, s.TreatAsSolidFloor, s.isSolid, s.isSolidTrans=yes,yes,no,no
    s.haveFire, s.getVehicleContainer, s.isBlockedTo=no,absent,no
    s.getObjects, s.getMovingObjects=emptyList,emptyList
    s.getBuilding=function() if z==1 then return w.def end end
    s.getRoom=function() if z==1 then return w.room elseif x<500 then return w.room0 end end
    return s
end
local function beginWorld()
    A.reset()
    w = { speed=1, time=100, lock=false, tiles={}, moves=0, surveys=0, frames=0, writes=0, visits=0, room0={}, data={} }
    w.room={getName=function() return "bedroom" end}
    w.def={containsXYZ=yes, isFullyStreamedIn=function() return w.loaded end}
    w.place={def=w.def,bounds={x1=900,x2=905,y1=898,y2=906}}
    w.map={getRoomAt=function() return w.room end,isValidSquare=yes,
        getBuildingAt=function(self,x,y,z) if z==1 or w.indoorRoad then return w.def end end}
    w.p=point(origin.x,origin.y)
    local p=w.p
    p.getX,p.getY,p.getZ=getX,getY,getZ
    p.isAsleep,p.getVehicle,p.isOutside=no,absent,yes
    p.getModData=function() return w.data end
    p.isBlockMovement=function() return w.lock end
    p.setBlockMovement=function(self,v) w.lock=v end
    p.getCurrentSquare=function() if not w.blank then return grid(math.floor(p.x),math.floor(p.y),p.z) end end
    p.getSquare,p.getMovingSquare=p.getCurrentSquare,p.getCurrentSquare
    p.setPosition=function(self,x,y,z) p.x,p.y,p.z=x,y,z end
    p.setCurrentSquareFromPosition,p.setMovingSquareNow=absent,absent
    p.setLastX,p.setLastY,p.setNextX,p.setNextY,p.setLastZ=absent,absent,absent,absent,absent
    p.teleportTo=function(self,x,y,z)
        w.moves=w.moves+1
        check(w.lock and w.data[TRIP] and w.cover,"move is protected")
        p:setPosition(math.floor(x),math.floor(y),z)
    end
    return p
end
isClient, isServer=no,no
getNumActivePlayers=function() return w.players or 1 end
getCore=function() return { isChallenge=no } end
getWorld=function() return {getMetaGrid=function() return w.map end} end
getSpecificPlayer=function(index) if index==0 then return w.p end end
getGameSpeed=function() return w.speed end
setGameSpeed=function(speed) w.speed=speed end
MainScreen={instance={isVisible=function() return w.menu end}}
Events={OnRenderTick={
    Add=function(fn) if w.failEvent then error("event unavailable") end w.frame=fn end,
    Remove=function(fn) if w.frame==fn then w.frame=nil end end }}
SC.Diagnostics={report=function(source,id,message,detail) w.error=message.." "..detail end}
SC.AddonText={resolve=function(s) return s end}
SC.ScenarioUI={
    showSite=function(name) w.cover=true w.shown=name end,
    returning=function() w.back=true end,
    hideSite=function() w.cover=false end,
}
SC.GameplayUtil={isDead=function() return w.dead end, call=function(s,k) return s[k](s) end,
    gridSquare=grid, nowMs=function() return w.time end, squareOccupyingObject=function(s) return s.chair end}
SC.Topology={squareHasStairs=no,squareHazards=function() return {} end}
SC.SpawnSafety={checkArrival=function(s) return not s.blocked end}
SC.PlaceBuildings={resolve=function(id,fresh,quiet)
    check(id=="house" and fresh and quiet,"fresh read-only place")
    if not w.absent then return w.place end
end,roomName=function(name) return name end,whole=function(x,a,b) return type(x)=="number" and x==math.floor(x) and x>=a and x<=b end,onMap=yes}
SC.StorySites={
    start=function(site,n,p)
        check(site==entry.site and n==2 and p==w.p and w.loaded,"loaded request includes player")
        w.surveys=w.surveys+1
        if w.denied then return nil,"home_no_clear_square" end
        return {room=w.room}
    end,
    step=function(job)
        check(w.speed==0 and w.lock,"survey paused")
        w.frames=w.frames+1
        if w.fault then error("survey interrupted") end
        if w.frames==1 then return nil end
        if w.reason then return false,w.reason end
        return true,{player=post,people={point(903,901,1)}}
    end,
}
local function accept(plan)
    check(same(w.p,point(902.5,901.5,1)) and same(plan.people[1],point(903,901,1)),"confirmed bedroom")
    w.writes=w.writes+1
    if w.refuse then return false,"save_storage_unavailable" end
    w.visits=w.visits+1
    return true
end
local function reject(id, reason, blocked)
    check(id==entry.id or blocked,"known rejected id")
    w.refused,w.pending=reason,blocked
end
local function tick(n)
    for _=1,n or 1 do
        w.time=w.time+20
        if w.frame then w.frame() end
    end
end
local function queue()
    check(A.begin(entry, accept, reject) and A.busy() and not w.cover,"queue does not hide game controls")
    check(not A.begin(entry, accept, reject) and w.writes==0 and not w.lock and w.moves==0,"pending before ready")
end
local function ended(reason,moves)
    check(not A.busy() and not w.frame and not w.cover and not w.lock and not w.data[TRIP],"restored controls " .. tostring(w.error) .. "/" .. tostring(w.refused))
    check(w.speed==1 and w.refused==reason and w.moves==moves,"finish "..tostring(reason).." "..tostring(w.refused).." "..tostring(w.error))
    if reason then check(w.visits==0,"no story on refusal") end
end
local function drive()
    queue()
    tick(15)
end

A.bindReady(function() return w.ready end)
beginWorld()
w.loaded=true
w.ready=true
queue()
tick(3)
check(w.surveys==0 and not w.lock and not w.cover,"wait for queued listeners")
w.ready=false
tick(5)
ended(nil,0)
beginWorld()
w.loaded=true
drive()
ended(nil,0)
check(w.visits==1 and w.frames==2 and w.surveys==1,"loaded once")
beginWorld()
w.speed=0
queue()
tick(3)
check(not w.lock and w.moves==0 and not w.cover,"external pause respected")
w.speed=1
tick(3)
check(same(w.p,road) and w.lock and w.moves==1 and w.frames==0 and w.cover and w.shown=="Home" and same(w.data[TRIP].origin,origin),"await entire map")
w.loaded=true
w.missing=906
tick(2)
check(w.surveys==0,"missing outer edge")
w.missing=nil
tick(1)
check(w.frames==0 and w.speed==0,"begin survey only")
tick(1)
check(w.frames==1 and w.writes==0,"one step only")
w.menu=true
w.time=w.time+10000
tick(2)
check(w.frames==1 and not w.cover,"menu holds scan with its controls visible")
w.menu=false
tick(2)
ended(nil,1)
check(w.visits==1 and w.writes==1,"one answer")
beginWorld()
w.indoorRoad=true
drive()
ended("home_inaccessible",0)
beginWorld()
w.absent=true
drive()
ended("home_not_a_house",0)
beginWorld()
w.room.getName=function() return "garage" end
drive()
ended("home_not_a_house",0)
beginWorld()
w.lock=true
check(A.begin(entry,accept,reject),"queued with existing lock")
tick(2)
check(w.refused=="site_interrupted" and not A.busy() and w.moves==0 and w.lock,"keep external lock")
beginWorld()
w.players=2
check(not A.begin(entry,accept,reject) and not A.busy(),"solo only")
beginWorld()
w.failEvent=true
check(not A.begin(entry,accept,reject) and not w.cover and not A.busy(),"restore after failed bind")
local function remote()
    beginWorld()
    queue()
    tick(2)
    check(w.data[TRIP] and same(w.p,road),"at temporary location")
    w.loaded=true
end
remote()
w.reason="site_occupied"
tick(9)
ended("site_occupied",2)
check(same(w.p,origin) and w.writes==0 and w.back,"return on refusal")
remote()
w.denied=true
tick(9)
ended("home_no_clear_square",2)
remote()
w.fault=true
tick(9)
ended("site_unsafe",2)
check(w.error and same(w.p,origin),"exception safely returned")
remote()
w.refuse=true
tick(9)
ended("save_storage_unavailable",2)
check(w.writes==1 and same(w.p,origin),"failed write rolls back")
remote()
w.loaded=false
w.time=w.time+16001
tick(8)
ended("home_unloaded",2)
remote()
w.reason="site_stash"
local normal=grid(120,112,0)
normal.chair=true
normal.isBlockedTo=function(self,s) return s.y==111 end
grid(121,112,0).getRoom=absent
grid(120,113,0).blocked=true
tick(8)
ended("site_stash",2)
check(same(w.p,point(119.5,112.5)),"blocked start uses reachable neighbor")
remote()
tick(1)
local marker=w.data[TRIP]
A.reset()
check(marker and w.data[TRIP]==marker and not w.lock and not w.cover and w.speed==1 and not w.frame,"exit during survey")
beginWorld()
w.p:setPosition(road.x,road.y,road.z)
w.data[TRIP]=marker
w.blank=true
A.recover(reject)
tick()
check(w.moves==0 and A.busy(),"await first square")
w.blank=false
tick(6)
ended("site_interrupted",1)
check(same(w.p,origin) and w.surveys==0 and w.writes==0,"owner absent recovery")
A.recover(reject)
check(not A.busy() and w.moves==1,"single-use marker")
beginWorld()
w.data[TRIP]=marker
w.p:setPosition(444,445,0)
A.recover(reject)
tick()
check(not A.busy() and w.moves==0 and w.pending and w.data[TRIP]==marker,"unmatched player")
beginWorld()
w.data[TRIP]={version=1,id=entry.id,origin=point(1/0,0),target=road}
A.recover(reject)
check(not A.busy() and w.pending and w.moves==0,"invalid marker")
-- Check the actual landing again when streaming or the last survey step
-- finishes. The map can change after the building was accepted.
beginWorld()
w.def.containsXYZ=no
drive()
ended("home_not_a_house",0)
remote()
w.p.isOutside=no
tick(8)
ended("site_unsafe",2)
remote()
grid(road.x,road.y,road.z).blocked=true
tick(8)
ended("site_unsafe",2)
remote()
w.def.isFullyStreamedIn=no
tick(3)
check(w.surveys==0,"await native streaming even with all edges present")
w.def.isFullyStreamedIn=yes
tick(6)
ended(nil,1)

local function unsafePost(setup)
    remote()
    tick(2)
    setup(grid(post.x,post.y,post.z))
    tick(8)
    ended("home_no_clear_square",2)
    check(w.writes==0 and same(w.p,origin),"last inspection refuses a changed post")
end
local function occupant()
    return {size=function() return 1 end, get=function() return {} end}
end
unsafePost(function(s) s.getMovingObjects=occupant end)
unsafePost(function(s) s.blocked=true end)
unsafePost(function(s) s.isSolidTrans=yes end)
unsafePost(function(s) s.haveFire=yes end)
unsafePost(function(s) s.getVehicleContainer=yes end)
unsafePost(function(s) s.getRoom=absent end)
local hazards=SC.Topology.squareHazards
unsafePost(function() SC.Topology.squareHasStairs=function(s) return s.z==1 end end)
SC.Topology.squareHasStairs=no
unsafePost(function() SC.Topology.squareHazards=function(s) return {explosiveTrap=s.z==1} end end)
SC.Topology.squareHazards=hazards
remote()
local last,following={},{}
w.p.setLastZ=function(self,z) last.z=z end
w.p.setLastX=function(self,x) last.x=x end
w.p.setLastY=function(self,y) last.y=y end
w.p.setNextX=function(self,x) following.x=x end
w.p.setNextY=function(self,y) following.y=y end
tick(8)
ended(nil,1)
check(same(w.p,last) and following.x==w.p.x and following.y==w.p.y,
    "all motion coordinates agree on the upstairs post")
remote()
w.p.getMovingSquare=absent
tick(8)
ended("site_unsafe",2)
check(w.writes==0 and same(w.p,origin),"stale moving square prevents commitment")
remote()
tick()
w.speed=1
tick(6)
ended("site_interrupted",2)
remote()
tick()
w.menu=true
tick()
w.time=w.time+16000
w.menu=false
tick(5)
ended(nil,1)

-- Protect a blocked return until the player has a safe ordinary post.
remote()
w.reason="site_occupied"
local blocked=w.data[TRIP]
for _,at in ipairs({{120,112},{121,112},{119,112},{120,111},{120,113}}) do
    grid(at[1],at[2],0).getMovingObjects=occupant
end
tick(9)
check(A.busy() and w.lock and w.cover and not w.refused and w.data[TRIP]==blocked,
    "no occupied post can finish a return")
w.time=w.time+16000
tick()
check(not A.busy() and w.pending and w.refused=="site_interrupted" and w.data[TRIP]==blocked
    and not w.frame and not w.cover and not w.lock and w.visits==0 and w.writes==0,
    "a failed return retains the saved marker and keeps the picker closed")
grid(120,112,0).getMovingObjects=emptyList
A.recover(reject)
tick(2)
check(A.busy() and w.lock and w.moves==2,"wait for a stable ordinary post without a second teleport")
tick(2)
ended("site_interrupted",2)
check(same(w.p,origin) and not w.pending,"original post available again")

-- A requested teleport has not necessarily rebound the current square yet.
remote()
w.reason="site_unsafe"
w.p.teleportTo=function() w.moves=w.moves+1 end
tick(8)
check(A.busy() and w.lock and same(w.p,road) and w.moves==2,"await the actual ordinary square")
w.p:setPosition(math.floor(origin.x),math.floor(origin.y),origin.z)
tick(4)
ended("site_unsafe",2)

local function resumeAtRoad()
    beginWorld()
    w.p:setPosition(road.x,road.y,road.z)
    local trip={version=1,id=entry.id,origin=point(origin.x,origin.y),target=point(road.x,road.y)}
    w.data[TRIP]=trip
    return trip
end
local function retained(trip,reason)
    check(w.data[TRIP]==trip and w.moves==0 and w.writes==0 and w.pending and w.refused=="site_interrupted"
        and not A.busy() and not w.frame and not w.lock and not w.cover,reason)
end
local trip=resumeAtRoad()
w.failEvent=true
A.recover(reject)
retained(trip,"ownerless recovery cannot bind its render event")
trip=resumeAtRoad()
trip.target.z=99
A.recover(reject)
retained(trip,"saved destination must be valid")
trip=resumeAtRoad()
SC.PlaceBuildings.onMap=no
A.recover(reject)
SC.PlaceBuildings.onMap=yes
retained(trip,"ordinary post missing from this map")

-- A queued restore is still waiting for game.ready. It must recheck the
-- same player, their actual location and the marker before moving.
trip=resumeAtRoad()
w.ready=true
A.recover(reject)
tick(3)
check(A.busy() and w.moves==0 and not w.lock,"recovery also waits for ready")
w.p:setPosition(444,445,0)
w.ready=false
tick(5)
retained(trip,"the player left the saved target before recovery")
trip=resumeAtRoad()
A.recover(reject)
w.p=point(444,445)
w.p.getModData=function() return w.data end
tick(5)
retained(trip,"do not move a replacement player")
trip=resumeAtRoad()
A.recover(reject)
local replacement={version=1,id=entry.id,origin=origin,target=road}
w.data[TRIP]=replacement
tick(5)
retained(replacement,"the old return cannot move on a replacement marker")
trip=resumeAtRoad()
A.recover(reject)
trip.origin.z=99
tick(5)
retained(trip,"the queued return rechecks a damaged marker")

resumeAtRoad()
w.lock=true
local writes=0
w.p.setBlockMovement=function() writes=writes+1 end
A.recover(reject)
tick(5)
check(not A.busy() and not w.pending and w.lock and writes==0 and same(w.p,origin) and not w.data[TRIP],
    "an existing input block remains owned by its caller")
trip=resumeAtRoad()
w.p.setBlockMovement=absent
A.recover(reject)
tick(5)
retained(trip,"a failed input block leaves a new attempt for later")

-- While game.ready runs or streaming yields, an outstanding claim can change.
trip=resumeAtRoad()
A.recover(reject)
trip.id="another.story:start"
tick(5)
retained(trip,"a marker no longer belongs to this transfer")
remote()
trip=w.data[TRIP]
w.lock=false
tick(5)
check(w.pending and w.moves==1 and w.data[TRIP]==trip and not A.busy() and not w.cover and w.writes==0,
    "a lost input lock permits no second move")

-- A callback can install its own marker before the old transfer detaches.
beginWorld()
w.loaded=true
check(A.begin(entry,function(plan)
    w.data[TRIP]=replacement
    return accept(plan)
end,reject),"queue a callback that replaces the marker")
tick(6)
check(w.data[TRIP]==replacement and w.visits==1 and not A.busy() and not w.lock,
    "cleanup only removes the marker it owns")

-- An external pause can arrive after the first frame of travel.
remote()
check(w.cover and w.speed==1,"covered before external pause")
w.speed=0
tick(2)
check(not w.cover and A.busy() and w.speed==0 and w.moves==1 and w.surveys==0,"external pause must release cover mid-trip")
w.time=w.time+16000
w.speed=1
tick()
check(w.cover and w.surveys==1 and w.speed==0,"resume reinstalls cover before survey")
tick(6)
ended(nil,1)

-- Closing the main menu normally requests speed 1, even when the
-- inspection itself owns a pause. Guard the return before moving.
remote()
tick(1)
check(w.cover and w.speed==0 and w.surveys==1,"own survey pause")
w.menu=true
tick()
check(not w.cover and w.lock,"menu visible with survey held")
w.menu=false
w.speed=1
tick(7)
check(not w.error and same(w.p,origin) and not w.pending,"covered return after unpausing from the menu")
ended("site_interrupted",2)

remote()
w.reason="site_occupied"
tick(3)
check(same(w.p,point(120,112)) and w.back and w.cover,"return in flight")
w.speed=0
tick(2)
check(not w.cover and A.busy() and w.speed==0 and w.moves==2,"external pause must release cover mid-return")
w.back=false
w.speed=1
tick()
check(w.cover and w.back,"resume restores the returning caption")
tick(4)
ended("site_occupied",2)

-- LF's own start: a listed way instead of a whole house, from a terrace.
do
    local terrace, plain = point(900, 920, 1), entry
    local calls = { prepared = 0, started = 0, stepped = 0 }
    local there, answer = false, { true, { player = post, people = { point(903,901,1) } } }
    entry = { id = "living-fellows:own", people = {{}}, site = { at = post, room = "bedroom", approach = terrace, label = "Station",
        wing = { settleMs = 200, loaded = function() return there end,
            prepare = function() check(w.cover and w.speed == 1, "rooms fill under the cover while time runs") calls.prepared = calls.prepared + 1 end,
            start = function(_, n, p) calls.started = calls.started + 1 check(n == 2 and p == w.p and w.time >= calls.ready + 200, "after they filled") return { room = w.room } end,
            step = function() calls.stepped = calls.stepped + 1 check(w.speed == 0 and w.lock, "paused") if calls.stepped > 1 then return unpack(answer) end end } } }
    local function go()
        calls.prepared, calls.started, calls.stepped, there = 0, 0, 0, false
        beginWorld()
        local real = grid
        SC.GameplayUtil.gridSquare = function(x,y,z) local s = real(x,y,z) if s and same(s, terrace) then s.getBuilding, s.getRoom = absent, absent end return s end
        w.p.getCurrentSquare = function() return SC.GameplayUtil.gridSquare(math.floor(w.p.x), math.floor(w.p.y), w.p.z) end
        queue()
        tick(4)
        check(same(w.p, terrace) and calls.prepared == 0 and w.cover, "waits on the terrace")
        there, w.loaded, calls.ready = true, true, w.time
        tick(30)
    end
    go()
    ended(nil, 1)
    check(calls.prepared == 1 and calls.started == 1 and w.visits == 1 and w.surveys == 0, "prepared once, never the house survey")
    answer = { false, "site_fire" }
    go()
    ended("site_fire", 2)
    check(same(w.p, point(120, 112)) or same(w.p, origin), "a refusal goes back")
    SC.GameplayUtil.gridSquare, entry = grid, plain
end

print("STORY_ADMISSION_PASS checks=" .. checks)
