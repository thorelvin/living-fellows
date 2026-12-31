-- SPDX-License-Identifier: MIT
-- Keep the LF supervisor, rescue service, stock queue, walk and completion
-- callbacks. Stand in for the game clocks, actors and their native methods.
local SC = LivingFellows
local R, S = SC.Rescue, SC.ActionSupervisor
local checks, f = 0, nil
local function check(value, message)
    checks = checks + 1
    assert(value, "rescue service " .. checks .. " " .. message)
end
local function denied(message, expected, value, reason)
    check(value == false and reason == expected, message .. " got " .. tostring(reason))
end
local changed, busy = "UI_SC_Context_Changed", "UI_SC_Rescue_Busy"
local wait, destination = "UI_SC_Rescue_Wait", "UI_SC_Rescue_Destination"
local function ground(q)
    function q:getChunk() return self end
    function q:TreatAsSolidFloor() return true end
    function q:HasStairs() return self.stairs == true end
    function q:haveFire() return self.fire == true end
    function q:getBrokenGlass() return self.glass end
    function q:isSolid() return false end
    function q:isSolidTrans() return false end
    function q:isHoppableTo() return false end
    function q:isWindowTo() return false end
    function q:isBlockedTo() return self.blocked == true end
end
local function square(x,y,z)
    local q = { getX = function() return x end, getY = function() return y end, getZ = function() return z end }
    ground(q)
    return q
end
BodyPartType = { LowerLeg_R = {}, LowerLeg_L = {} }
MoodleType = { ENDURANCE = {}, HEAVY_LOAD = {} }
BehaviorResult = { Succeeded = {}, Failed = {} }
function getSpecificPlayer(i) if i == 0 then return f.localPlayer end end
function getCell() return { getGridSquare = function(_,x,y,z)
    if x == 10 and y == 12 and z == 0 then return f.target end
end } end
function getText(key) return key end
local function person(x)
    local q, actions, path = square(x,10,0), {}, {}
    function actions:isEmpty() return #self == 0 end
    function actions:get(i) return self[1+i] end
    function actions:size() return #self end
    function path:isMovingUsingPathFind() return self.active == true end
    function path:cancel() self.active = false end
    function path:pathToLocation(a,b,c) self.active, self.x, self.y, self.z = true,a,b,c end
    function path:update() return self.result end
    local a = { __class = "IsoPlayer", path = path, actions = actions, square = q }
    a.breath,a.load,a.reads=0,0,0
    function a:getMoodles() return self end
    function a:getMoodleLevel(kind)
        if self.broken then error("missing helper state") end
        self.reads=self.reads+1
        if kind == MoodleType.ENDURANCE then return self.breath end
        if kind == MoodleType.HEAVY_LOAD then return self.load end
    end
    function a:getX() return x + .25 end
    function a:getY() return 10.5 end
    function a:getZ() return 0 end
    function a:DistTo(other) return math.abs(self:getX()-other:getX()) end
    function a:getCurrentSquare() return self.square end
    function a:getCharacterActions() return self.actions end
    function a:getPathFindBehavior2() return self.path end
    function a:getTimedActionToRetrigger() return self.retrigger end
    function a:setTimedActionToRetrigger(value) self.retrigger = value end
    function a:getBodyDamage() return self end
    function a:getBodyPart(side) if side == BodyPartType.LowerLeg_R then return self end end
    function a:getFractureTime() return self.wound end
    function a:isSplint() return self.splint == true end
    function a:getSplintFactor() return self.factor or 0 end
    function a:isPlayerMoving() return self.moving == true end
    function a:getVehicle() return self.car end
    function a:getPrimaryHandItem() return self.primary end
    function a:getSecondaryHandItem() return self.secondary end
    function a:isDead() return self.dead == true end
    function a:isAsleep() return self.asleep == true end
    function a:pressedCancelAction() return self.cancel == true end
    function a:pressedMovement() return false end
    function a:isLocalPlayer() return true end
    function a:isDraggingCorpse() return false end
    function a:setIsFarming() end
    function a:setPath2() end
    function a:setHaloNote(key) self.notice = key end
    function a:StartAction(handle)
        if not f.rejectStart then
            self.actions[1] = handle
            handle.owner:start()
        end
    end
    return a
end

LuaTimedActionNew = { new = function(action,p)
    local handle = { owner = action }
    function handle:isStarted() return true end
    function handle:setPathfinding() end
    function handle:setAllowedWhileDraggingCorpses() end
    function handle:forceStop()
        f.stopped = f.stopped + 1
        action:stop()
        if p.actions[1] == self then p.actions[1] = nil end
    end
    function handle:forceComplete()
        p.actions[1] = nil
        action:perform()
    end
    return handle
end }

SC.Registry = {
    idOf = function(a) if a == f.actor or a == f.replacement then return "sc-care" end end,
    byId = function(id) if id == "sc-care" then return f.entry end end,
    isActive = function(a,id) return f.active and a == f.entry.actor and id == f.entry.id end,
    blocksMovement = function(a) return f.entry.actor == a and f.entry.rescueLeg ~= nil end,
}
SC.CompanionLife = {
    ownsDeparture = function() return f.leaving end, ownsTurning = function() return f.turning end,
}
SC.Commands = {
    postPatient = function(a,record)
        if a ~= f.actor or record ~= f.entry or not record.recruited or not f.active then return false end
        f.posts = f.posts + 1
        return not f.rejectPost
    end,
    isTemporaryStay = function() return f.temporary end,
}
SC.Diagnostics.report = function() f.faults = f.faults + 1 end
SC.Actor = {
    holdInjury = function() f.held = f.held + 1 end,
    injuryAtRest = function() return not f.unsettled end,
    liftPatient = function(a,p,assisted)
        f.lifts = f.lifts + 1
        if f.wall then return "blocked_wall" end
        f.grip, f.assisted = true, assisted
        return "lifting"
    end,
    supportPatient = function(a,p)
        f.advances = f.advances + 1
        if f.raise then error("native observation failed") end
        -- SCRescueLink.eligible continuously checks the actual leg.
        if a.wound <= 0 or f.assisted and (not a.splint or a.factor <= 0) then return "interrupted" end
        if f.dropping then return "released" end
        return f.phase
    end,
    lowerPatient = function() f.dropping = not f.unsafe return f.dropping end,
    releasePatient = function(a,p)
        f.releases = f.releases + 1
        f.releasedActor, f.releasedPlayer, f.grip = a,p,false
        return true
    end,
    canSavePatient = function() return not f.unsafe end,
    pendingPatientPost = function(a) return f.pending and a == f.actor end,
    patientPost = function(a,p,linked)
        if a == f.actor and p == f.player and f.grip == linked then return f.dry end
    end,
    dormantPatientPost = function(a,p,linked,right)
        f.reads = (f.reads or 0) + 1
        if a == f.actor and p == f.player and f.grip == linked and right then return f.dormant end
    end,
    facePatient = function(a,p,x,y,z)
        f.faces = (f.faces or 0) + 1
        if not f.crooked then return false end
        f.crooked, f.phase = nil, "busy"
        return true
    end,
    walkPatient = function(a,p,x,y,z)
        f.plans = f.plans + 1
        f.x, f.y, f.z = x,y,z
        return not f.blocked and f.grip and f.assisted and a == f.actor and p == f.player
    end,
    finishPatientWalk = function() f.arrivals = f.arrivals + 1 return not f.rejectArrival end,
}
local function tick()
    SC_TEST_CLOCK = SC_TEST_CLOCK + 20
    R.update()
end
local function fresh(ordinary)
    if f then R.release() end
    local a,p = person(11),person(10)
    f = { player=p, actor=a, localPlayer=p, replacement=person(11), active=true,
        entry={actor=a,id="sc-care",recruited=true}, target=square(10,12,0), phase="ready",
        stopped=0, lifts=0, plans=0, arrivals=0, releases=0, posts=0, held=0, advances=0, faults=0 }
    a.wound = 18
    if not ordinary then assert(R.mark(a,"right")) end
    return a,p
end
local function begin(mode)
    local a,p = fresh()
    if mode == "help_walk" then a.splint,a.factor=true,1 end
    assert(R.act(a,p,mode))
    tick()
    assert(R.linked(p)==a)
    return a,p,S.current(a)
end
local function walking()
    local a,p,token = begin("help_walk")
    assert(R.walkWith(a,p,f.target))
    local queue = ISTimedActionQueue.getTimedActionQueue(p)
    return a,p,token,queue,queue.current
end
-- A walk in another direction: turn on the spot, then the same single walk.
do
    local a,p,token = begin("help_walk")
    local queue = ISTimedActionQueue.getTimedActionQueue(p)
    f.crooked = true
    check(R.walkWith(a,p,f.target) and f.plans==0 and not queue.current and R.linked(p)==a,
        "the pair turns before any walk is queued")
    tick()
    denied("no second walk while turning",wait,R.walkWith(a,p,f.target))
    denied("no release while turning",wait,R.act(a,p,"set_down"))
    f.phase = "ready"
    tick()
    check(f.plans==1 and f.faces==1 and queue.current and #queue.queue==1 and R.linked(p)==a,
        "the walk starts once the turn is done")
    f.crooked = nil
    a,p = begin("help_walk")
    f.crooked = true
    assert(R.walkWith(a,p,f.target))
    p.cancel = true
    tick()
    check(not R.linked(p) and f.plans==0 and f.releases==1, "cancelling the turn lets go and never walks")
    a,p = begin("help_walk")
    f.crooked = true
    assert(R.walkWith(a,p,f.target))
    f.blocked, f.phase = true, "ready"
    tick()
    check(not R.linked(p) and f.releases==1, "a way blocked during the turn ends the help")
end
local a,p = fresh()
local other = f.replacement
check(R.status(a,p)=="down" and R.blocksMovement(a), "the marked patient cannot walk alone")
local observed = f.held
denied("must splint", changed, R.act(a,p,"help_walk"))
a.splint = true
denied("ineffective splint", changed, R.act(a,p,"help_walk"))
a.factor = 1
check(R.status(a,p)=="assisted" and R.blocksMovement(a) and f.held==observed,
    "checking effective treatment cannot unlock ordinary travel or change the pose")
denied("wrong helper", changed, R.act(a,other,"carry"))
denied("wrong patient", changed, R.act(other,p,"carry"))
f.leaving = true
denied("leaving", busy, R.act(a,p,"carry"))
f.leaving, f.turning = false,true
denied("turning", busy, R.act(a,p,"carry"))
f.turning, f.temporary = false,true
denied("temporary stay", busy, R.act(a,p,"carry"))
f.temporary, f.unsettled = false,true
denied("not at rest", wait, R.act(a,p,"carry"))
f.unsettled, a.primary = false,{}
denied("patient hand", "UI_SC_Rescue_FreeHands", R.act(a,p,"carry"))
a.primary,p.secondary = nil,{}
denied("helper hand", "UI_SC_Rescue_FreeHands", R.act(a,p,"carry"))
p.secondary,p.square = nil,square(10,10,1)
denied("different level", "UI_SC_Rescue_MoveCloser", R.act(a,p,"carry"))
p.square = a.square
denied("a first lift needs separate squares", "UI_SC_Rescue_MoveCloser", R.act(a,p,"carry"))
check(not S.current(a) and f.lifts == 0, "no token for a shared first square")
f.pending = true
check(R.available(a,p,"carry"), "an interrupted patient may be picked up again")
f.pending = nil
p.square,p.moving = square(10,10,0),true
denied("moving helper", busy, R.act(a,p,"carry"))
p.moving,p.retrigger = false,{}
denied("stock retrigger work", busy, R.act(a,p,"carry"))
p.retrigger = nil
local queue=ISTimedActionQueue.getTimedActionQueue(p)
queue.queue[1]={}
denied("queued work", busy, R.act(a,p,"carry"))
queue.queue[1]=nil
check(f.lifts==0 and not S.current(a), "all prior refusals precede acquisition")
f.wall=true
local mattress = { x=10, y=10, z=0, sprite="test_bed" }
f.entry.patientBed = mattress
denied("native barrier", "UI_SC_Rescue_MoveCloser", R.act(a,p,"carry"))
check(f.lifts==1 and not S.current(a) and not R.linked(p), "failed lift releases ownership")
check(f.entry.patientBed==mattress, "failed native lift keeps the mattress")

a,p = fresh()
f.entry.patientBed = mattress
check(R.act(a,p,"carry") and R.status(a,p)=="carry" and R.linked(p)==a and not f.assisted,
    "untreated carry starts with exact helper")
check(not f.entry.patientBed, "only a successful lift retires the mattress")
check(S.current(a).owner=="rescue" and S.current(a).action=="carry", "real supervisor owns carry")
denied("second lift",busy,R.act(a,p,"carry"))
denied("set down by a stale player",changed,R.act(a,f.replacement,"set_down"))
check(f.lifts==1 and not f.dropping, "stale actions do not touch the grip")
denied("cannot lower during lift", wait, R.act(a,p,"set_down"))
denied("cannot walk when carried", changed, R.walkWith(a,p,f.target))
tick()
f.unsafe=true
denied("unsafe landing", "UI_SC_Rescue_Landing", R.act(a,p,"set_down"))
local point, reason = R.savePosition(f.entry,a)
check(not point and reason=="no safe landing","no unsafe saved tile")
f.unsafe=false
point,reason = R.savePosition(f.entry,a)
check(point and point.x==11.25 and point.y==10.5 and point.z==0 and reason==nil,
    "save uses the precise safe patient position")
local wrong={actor=other,id=f.entry.id}
point,reason=R.savePosition(wrong,other)
check(point==nil and reason==nil,"unrelated records are not linked")
point,reason=R.savePosition(wrong,a)
check(point==nil and reason=="no safe landing","wrong record cannot claim the held actor")
point,reason=R.savePosition(f.entry,other)
check(point==nil and reason=="no safe landing","wrong actor cannot claim the held record")
check(R.act(a,p,"set_down"),"lower on safe ground")
denied("no repeated lowering",wait,R.act(a,p,"set_down"))
tick()
check(not R.linked(p) and not S.current(a) and f.posts==2 and f.releases==1
    and R.blocksMovement(a) and not p.notice, "released once with ordinary warning state intact")
a,p=fresh()
a.splint,a.factor=true,1
f.phase="busy"
check(R.act(a,p,"help_walk"),"begin assisted lift")
tick()
denied("no walk during lift",wait,R.walkWith(a,p,f.target))
f.phase="ready"
tick()
local token=S.current(a)
denied("bad link patient",changed,R.walkWith(f.replacement,p,f.target))
denied("bad link helper",changed,R.walkWith(a,f.replacement,f.target))
denied("stale destination",destination,R.walkWith(a,p,square(10,12,0)))
for _,danger in ipairs({"glass","fire","stairs"}) do
    f.target[danger]=true
    denied("direct walk refuses "..danger,destination,R.walkWith(a,p,f.target))
    f.target[danger]=nil
end
check(f.plans==0 and f.grip and S.current(a)==token,"unsafe destination cannot start a plan or drop the patient")
p.actions[1]={}
denied("no competing helper action",destination,R.walkWith(a,p,f.target))
check(f.plans==0 and f.grip and p.actions[1]~=nil,"do not flush the existing helper action")
p.actions[1]=nil
f.blocked=true
denied("no clear path",destination,R.walkWith(a,p,f.target))
check(f.plans==1 and f.grip,"rejected path permits another destination")
f.blocked=false
check(R.walkWith(a,p,f.target) and f.x==10.5 and f.y==12.5 and f.z==0
    and p.path.x==10 and p.path.y==12 and p.path.z==0,"native patient and stock walk get the same destination")
queue=ISTimedActionQueue.getTimedActionQueue(p)
check(queue.current and queue.current==queue.queue[1] and queue.current.action==p.actions[1],
    "both queue heads carry the exact path action")
denied("overlapping walk",wait,R.walkWith(a,p,f.target))
denied("drop while walking","UI_SC_Rescue_Landing",R.act(a,p,"set_down"))
p.path.result=BehaviorResult.Succeeded
queue.current:update()
tick()
tick()
check(f.arrivals==1 and f.releases==0 and R.linked(p)==a and S.current(a)==token
    and not queue.current and not p.path.active,"stock completion settles once and retains assisted contact")
check(R.act(a,p,"set_down"),"stop helping after arrival")
tick()
check(f.releases==1 and not R.linked(p) and R.status(a,p)=="assisted" and R.blocksMovement(a),
    "arrival never unlocks ordinary travel")

local walk
a,p,token,queue,walk=walking()
check(S.cancel(a,"care_cancelled",nil,true) and f.stopped==1 and not queue.current
    and not p.path.active and not S.current(a),"supervisor cancellation stops only our stock walk")
check(f.releases==1 and f.posts==1 and not R.linked(p),"defer the post while the token is cancelling")
tick()
tick()
check(f.posts==2 and f.releases==1 and R.blocksMovement(a),"repost once after removing the token")
local previous = token
check(R.act(a,p,"carry"),"carry also allowed after splint")
token=S.current(a)
previous.onCancel(a,"stale_callback",previous)
walk.result=BehaviorResult.Succeeded
walk.onCompleteFunc(walk.onCompleteArgs[1])
tick()
check(R.linked(p)==a and S.current(a)==token and f.arrivals==0 and f.releases==1,
    "old cancel and walk callbacks cannot release the replacement")
R.release(f.replacement)
check(R.linked(p)==a,"another patient's cleanup is a no-op")
R.release(a)
R.release(a)
check(not S.current(a) and f.releases==2 and f.posts==3,"explicit release is idempotent")

a,p,token,queue,walk=walking()
p.cancel=true
tick()
check(f.stopped==1 and not queue.current and not p.actions[1] and not S.current(a)
    and p.notice=="UI_SC_Rescue_Interrupted" and f.releases==1,"player interrupt cancels the exact action")
a,p,token,queue,walk=walking()
p.path.result=BehaviorResult.Failed
walk:update()
tick()
check(f.stopped==1 and not S.current(a) and f.arrivals==0 and f.releases==1,
    "failed path is not an arrival or second cancellation")
a,p,token,queue,walk=walking()
f.rejectArrival=true
p.path.result=BehaviorResult.Succeeded
walk:update()
tick()
check(f.arrivals==1 and f.stopped==0 and not S.current(a) and not f.grip,
    "failed patient arrival releases without stopping an already completed walk")
a,p=begin("help_walk")
f.rejectStart=true
denied("native walk rejected by player",destination,R.walkWith(a,p,f.target))
check(f.plans==1 and f.releases==1 and not S.current(a) and f.stopped==0,
    "failed start rolls back the native support plan without touching a missing head")

-- A stale queue reference, a new current action, a replaced Lua head and a
-- replaced native head are four different ways to lose the walk.
for _,part in ipairs({"queue","current","head","native"}) do
    a,p,token,queue,walk=walking()
    local foreign={name="other work"}
    local owner=queue
    if part=="queue" then
        owner={current=walk,queue={walk}}
        ISTimedActionQueue.queues[p]=owner
    elseif part=="current" then owner.current=foreign
    elseif part=="head" then owner.queue[1]=foreign
    else p.actions[1]=foreign end
    local original, first, native=owner.current,owner.queue[1],p.actions[1]
    tick()
    check(not S.current(a) and not R.linked(p) and f.releases==1 and f.arrivals==0,
        "lost "..part.." releases the grip")
    check(f.stopped==0 and owner.current==original and owner.queue[1]==first and p.actions[1]==native,
        "foreign "..part.." remains untouched")
end

a,p=begin("carry")
local before=f.advances
f.localPlayer=f.replacement
check(not R.linked(p) and not R.linked(f.localPlayer) and R.status(a,p)==nil,
    "the old and replacement helper cannot inherit each other's session")
point,reason=R.savePosition(f.entry,a)
check(point==nil and reason=="no safe landing","no save through a stale player")
tick()
check(f.advances==before and not S.current(a) and f.releasedPlayer==p,
    "release the original player instead of advancing a stale pair")
for _,swap in ipairs({"actor","record","roster","inactive"}) do
    a,p=begin("carry")
    before=f.advances
    if swap=="actor" then f.entry.actor=f.replacement
    elseif swap=="record" then f.entry={actor=a,id="sc-care",recruited=true,rescueLeg="right"}
    elseif swap=="roster" then f.entry.recruited=false
    else f.active=false end
    check(not R.linked(p),"stale "..swap.." loses the current link")
    tick()
    check(f.releasedActor==a and f.advances==before and f.releases==1 and not S.current(a),
        "retired "..swap.." releases the original patient")
    check(f.posts==1,"retired "..swap.." does not receive a stale post")
end

a,p=begin("carry")
a.wound=0
check(R.status(a,p)==nil and R.mobility(a)=="down" and R.blocksMovement(a),
    "healed during contact stays protected until release")
tick()
check(f.releases==1 and not R.linked(p) and R.mobility(a)=="independent" and not R.blocksMovement(a),
    "healed patient walks independently after release")
a,p=begin("help_walk")
a.splint=false
tick()
check(not R.linked(p) and R.status(a,p)=="down" and R.blocksMovement(a),"losing the splint returns to rest")
a,p=begin("carry")
f.raise=true
tick()
check(not S.current(a) and f.releases==1 and f.faults==1 and p.notice=="UI_SC_Rescue_Interrupted",
    "a failed observation cannot leak the token or grip")
a,p=begin("carry")
check(S.complete(S.current(a), "retired"),"retire the old owner")
local foreign=S.begin(a,{owner="work",action="medical",priority=S.Priority.WORK,phase="approaching"})
check(foreign~=nil,"replacement work is accepted")
tick()
check(S.current(a)==foreign and f.releases==1 and f.posts==1,
    "stale rescue cannot cancel another supervisor owner or overwrite its post")
S.cancel(a,"test_complete",nil,true)
-- Mid-crossing the post is for a save only, never a release destination.
do
    local patient,helper,lease = begin("carry")
    f.dry,f.unsafe = { x=9.375, y=10.5, z=1 },true
    local dry,why,only = R.savePosition(f.entry,patient)
    check(dry==f.dry and not why and only and S.current(patient)==lease and f.grip
        and patient:getX()==11.25 and patient:getZ()==0,"held crossing saves only the dry seat")
    denied("dry post cannot permit lowering", "UI_SC_Rescue_Landing",R.act(patient,helper,"set_down"))
    f.pending = true
    R.release()
    dry,why,only = R.savePosition(f.entry,patient)
    check(dry==f.dry and not why and only and not f.grip and not S.current(patient),
        "interrupted crossing retains the post without the grip")
    local changedRecord={actor=patient,id=f.entry.id,rescueLeg="right",recruited=true}
    dry,why = R.savePosition(changedRecord,patient)
    check(not dry and why=="no safe landing","interrupted post remains bound to the record")
    f.localPlayer=f.replacement
    dry,why = R.savePosition(f.entry,patient)
    check(not dry and why=="no safe landing","interrupted post rejects a different helper")
    f.localPlayer,f.dry=helper,nil
    dry,why = R.savePosition(f.entry,patient)
    check(not dry and why=="no safe landing","blocked landing cannot save stair coordinates")
    f.pending=false
    dry,why = R.savePosition(f.entry,patient)
    check(not dry and not why,"ordinary patient still uses physical position")
end
-- Only the matching native pair and the same registered injury may retain
-- current inventory against a blocked landing. No live solution is implied.
do
    local patient,helper,lease = begin("carry")
    f.unsafe,f.dormant = true,{ x=9.875, y=10.25, z=1 }
    local blocked, why = R.savePosition(f.entry,patient)
    check(not blocked and why=="no safe landing" and not f.reads, "blocked save remains strict")
    check(R.dormantPosition(f.entry,patient)==f.dormant and f.reads==1 and S.current(patient)==lease
        and R.linked(helper)==patient, "exact held witness without a release")
    denied("dormant point cannot lower", "UI_SC_Rescue_Landing",R.act(patient,helper,"set_down"))
    local forged = { actor=patient,id=f.entry.id,rescueLeg="right",recruited=true }
    check(not R.dormantPosition(forged,patient) and not R.dormantPosition(f.entry,f.replacement),
        "refuse replacement patient or record")
    f.localPlayer = f.replacement
    check(not R.dormantPosition(f.entry,patient), "refuse changed local player")
    f.localPlayer,f.active = helper,false
    check(not R.dormantPosition(f.entry,patient), "refuse inactive patient")
    f.active,f.entry.rescueLeg = true,"other"
    local leg = patient.getBodyPart
    patient.getBodyPart = function() return patient end
    check(not R.dormantPosition(f.entry,patient) and f.reads == 1, "refuse unknown injury side")
    patient.getBodyPart = leg
    f.entry.rescueLeg,patient.wound = "right",0
    check(not R.dormantPosition(f.entry,patient), "refuse healed injury")
    patient.wound = 18
    assert(S.complete(lease,"superseded"))
    check(not R.dormantPosition(f.entry,patient) and f.reads==1, "stale token cannot borrow a witness")
    f.pending = true
    R.release()
    check(R.dormantPosition(f.entry,patient)==f.dormant and not f.grip, "interruption retains its own witness")
    local work = assert(S.begin(patient,{owner="work",action="medical",priority=S.Priority.WORK,phase="approaching"}))
    check(not R.dormantPosition(f.entry,patient) and S.current(patient)==work, "foreign owner keeps its claim")
    assert(S.complete(work,"complete"))
    f.localPlayer = f.replacement
    check(not R.dormantPosition(f.entry,patient), "native post rejects a different helper after interruption")
    f.localPlayer,f.pending = helper,false
    check(not R.dormantPosition(f.entry,patient), "an ordinary patient has no dormant witness")
end
-- Do not take a grip or a route for an exhausted or overburdened helper.
do
    for _,mode in ipairs({"carry","help_walk"}) do
        local patient,helper = fresh()
        patient.splint,patient.factor = true,1
        helper.breath,helper.load = 2,2
        patient.breath,patient.load = 4,4
        check(R.available(patient,helper,mode),"both helper levels accept two for "..mode)
        helper.breath = 3
        denied("exertion before "..mode,"UI_SC_Rescue_Rest",R.act(patient,helper,mode))
        helper.breath,helper.load = 2,3
        denied("heavy load before "..mode,"UI_SC_Rescue_Load",R.act(patient,helper,mode))
        helper.load = -1
        denied("invalid load before "..mode,changed,R.act(patient,helper,mode))
        helper.load,helper.breath = 0,2.5
        denied("invalid exertion before "..mode,changed,R.act(patient,helper,mode))
        helper.broken = true
        denied("unreadable levels before "..mode,changed,R.act(patient,helper,mode))
        check(f.lifts==0 and not S.current(patient) and f.posts==1 and not R.linked(helper),
            "no patient or supervisor change on refusal")
        helper.broken,helper.breath,helper.load = false,2,2
        check(R.act(patient,helper,mode),"rested helper can start "..mode)
        tick()
        check(not helper.notice,"patient levels do not count against the helper")
    end
    local patient,helper,owner = begin("carry")
    helper.breath,helper.moving,f.unsafe = 4,true,true
    local reads = helper.reads
    tick()
    check(not helper.notice and reads==helper.reads,"defer periodic strain check for a second")
    SC_TEST_CLOCK = SC_TEST_CLOCK+1000
    tick()
    check(helper.notice=="UI_SC_Rescue_Pause" and f.grip and S.current(patient)==owner
        and not f.dropping and f.releases==0,"warn without dropping a moving patient")
    helper.notice,helper.moving = nil,false
    SC_TEST_CLOCK = SC_TEST_CLOCK+1000
    tick()
    check(not helper.notice and R.linked(helper)==patient,"one warning per grip")
    denied("fatigue cannot bypass a bad landing","UI_SC_Rescue_Landing",R.act(patient,helper,"set_down"))
    f.unsafe=false
    check(R.act(patient,helper,"set_down"),"tired helper still has Set down")
    tick()
    check(not S.current(patient) and f.releases==1 and f.posts==2,"one safe release after strain")

    local injured,partner,lease,q,head = walking()
    partner.load=4
    SC_TEST_CLOCK=SC_TEST_CLOCK+1000
    tick()
    check(partner.notice=="UI_SC_Rescue_Pause" and S.current(injured)==lease and q.current==head
        and q.queue[1]==head and partner.actions[1]==head.action and f.stopped==0 and f.grip,"strain keeps the approved walk and both queue heads")
    partner.path.result=BehaviorResult.Succeeded
    head:update()
    tick()
    check(f.arrivals==1 and R.linked(partner)==injured,"finish the agreed leg before another check")
    denied("new leg checks load","UI_SC_Rescue_Load",R.walkWith(injured,partner,f.target))
    partner.breath,partner.load=4,0
    denied("new leg checks exertion","UI_SC_Rescue_Rest",R.walkWith(injured,partner,f.target))
    partner.broken=true
    denied("unreadable next leg",changed,R.walkWith(injured,partner,f.target))
    check(f.plans==1 and f.grip and f.releases==0 and not q.current,"no second route or forced loss of grip")
    check(R.act(injured,partner,"set_down"),"Stop helping is independent of the helper reading")
    tick()
    check(not R.linked(partner) and not S.current(injured) and f.releases==1,"one release after walking")

    patient,helper,owner = begin("carry")
    helper.broken=true
    SC_TEST_CLOCK=SC_TEST_CLOCK+1000
    tick()
    check(f.grip and S.current(patient)==owner and f.faults==0 and not helper.notice,
        "a failed advisory reading cannot interrupt contact")
    helper.broken,helper.breath=false,4
    SC_TEST_CLOCK=SC_TEST_CLOCK+1000
    tick()
    check(helper.notice=="UI_SC_Rescue_Pause","the next grip gets its own warning")
    R.release()
end
-- Public requests are suggestions. Only the LF confirmation can take a
-- stationary recruit out of ordinary orders, then the live seat must settle.
do
    local author, hooks = {}, {}
    local function event(name) f.events[#f.events+1]=name end
    function hooks.authorized(owner) return owner==author and not f.disabled end
    function hooks.started(owner,id,action)
        assert(owner==author and id=="sc-care")
        event("start:"..action)
    end
    function hooks.declined(owner,id,action,cause)
        assert(owner==author and id=="sc-care" and cause=="changed")
        event("decline:"..action)
    end
    function hooks.progress(s,phase)
        assert(s.actor==f.actor and s.player==f.player and s.entry==f.original)
        event(phase)
    end
    function hooks.update() f.updates=f.updates+1 end
    function hooks.clear(who) f.cleared=who or "all" end
    R.bindOffers(hooks)
    local post=SC.Commands.postPatient
    function SC.Commands.peekExisting() return f.commands end
    function SC.Commands.postPatient(actor,entry)
        if not post(actor,entry) then return false end
        f.commands.order="stay"
        f.commands.commandSerial=f.commands.commandSerial+1
        return true
    end
    SC.CompanionControl={onErrand=function() return f.errand end}
    SC.BaseLife={restriction=function() if f.exiled then return "exiled" end end}
    SC.NativeActions={
        activityStatus=function() f.recovered=f.recovered+1 return f.activity or "none" end,
        visualToken=function() return f.visual end,
        workKind=function() return f.work end,
        needsStatus=function() return false,f.needs end,
    }
    SC.Positioning={
        activeConversation=function() f.observed=f.observed+1 return f.talk end,
        debug=function() return {conversation=f.talk} end,
    }
    function getCell() return {getGridSquare=function(_,x,y,z)
        for _,q in ipairs({f.player.square,f.actor.square,f.target}) do
            if q:getX()==x and q:getY()==y and q:getZ()==z then return q end
        end
    end} end
    local function ordinary()
        local x,h=fresh(true)
        f.commands={recruited=true,care={},order="follow",commandSerial=8}
        f.original=f.entry
        f.events,f.updates,f.recovered,f.observed={},0,0,0
        f.left=person(11)
        f.left.wound=0
        function x:getBodyPart(side)
            if side==BodyPartType.LowerLeg_R then return self end
            if side==BodyPartType.LowerLeg_L then return f.left end
        end
        function x:isMoving() return self.moving==true end
        function x:hasPendingMovement() return self.pending==true end
        function x:getPath2() return self.path2 end
        function x:getCompanionMovementOwner() return self.owner or "none" end
        function x:isCompanionTacticalMovement() return false end
        ground(x.square)
        ground(h.square)
        ground(f.target)
        return x,h
    end
    local function history() return table.concat(f.events,",") end
    local function clean()
        return f.entry.rescueLeg==nil and f.commands.order=="follow" and f.commands.commandSerial==8
            and f.posts==0 and f.held==0 and f.lifts==0 and f.recovered==0 and f.observed==0
            and history()=="" and not R.linked(f.player)
    end
    local x,h=ordinary()
    local rev=R.revision()
    for i=1,3 do
        local ok,r,side=R.offerCandidate(x,h,"carry")
        check(ok and not r and side=="right" and R.revision()==rev and clean()
            and not ISTimedActionQueue.queues[h],"no speculative enrollment, queue or action recovery")
        tick()
    end
    check(f.updates==3 and clean(),"no approval by polling")
    denied("wrong requestor",changed,R.approve(x,h,"carry",nil,{}))
    denied("unsupported action",changed,R.approve(x,h,"healing",nil,author))
    denied("fresh unbraced helper",changed,R.approve(x,h,"help_walk",nil,author))
    denied("cannot walk without link",changed,R.approve(x,h,"walk_with",f.target,author))
    denied("cannot lower without link",changed,R.approve(x,h,"set_down",nil,author))
    check(clean() and rev==R.revision(),"no changes on refusal")
    for _,case in ipairs({
        {"no injury",function(a) a.wound=0 end},
        {"both legs",function() f.left.wound=3 end},
        {"invalid fracture",function(a) a.wound=math.huge end},
        {"unregistered",function() f.active=false end},
        {"unrecruited",function() f.entry.recruited=false end},
        {"hostile",function() f.commands.care.playerHostile=true end},
        {"ceasefire",function() f.commands.care.playerCeasefire=true end},
        {"faction",function() f.entry.factionId="unsafe" end},
        {"busy order",function() f.commands.order="base_duty" end},
        {"moving",function(a) a.moving=true end},
        {"native attack",function(a) a.owner="attack" end},
        {"native reaction",function(a) a.owner="reaction" end},
        {"native grapple",function(a) a.owner="grapple" end},
        {"tactical target",function() f.commands.tacticalTarget={} end},
        {"own route stop",function() f.errand=true end},
        {"queued",function(a) a.pending=true end},
        {"work",function() f.work="gear" end},
        {"result",function() f.needs="eat" end},
        {"visual",function() f.visual={} end},
        {"conversation",function() f.talk={} end},
        {"hold",function() f.temporary=true end},
        {"blocked",function(a) a.square.blocked=true end},
        {"no floor",function(a) a.square.stairs=true end},
        {"excess load",function(_,p) p.load=3 end},
        {"changed serial range",function() f.commands.commandSerial=9999999 end},
        {"malformed serial",function() f.commands.commandSerial=1.5 end},
        {"changed floor square",function(a) a.getX=function() return 10.95 end end},
    }) do
        x,h=ordinary()
        case[2](x,h)
        local order=f.commands.order
        check(R.offerCandidate(x,h,"carry")==false and R.approve(x,h,"carry",nil,author)==false
            and f.commands.order==order and f.posts==0 and not f.entry.rescueLeg
            and f.recovered==0 and f.observed==0,"refuse before ownership "..case[1])
    end
    x,h=ordinary()
    f.rejectPost=true
    denied("ordinary order refused",busy,R.approve(x,h,"carry",nil,author))
    check(not f.entry.rescueLeg and f.held==0 and f.lifts==0 and f.commands.order=="follow","failed order leaves no marker")
    local function consent()
        local actor,helper=ordinary()
        f.unsettled=true
        local old=R.revision()
        local ok,r=R.approve(actor,helper,"carry",nil,author)
        assert(ok and r==wait and R.revision()>old and f.entry.rescueLeg=="right" and f.posts==1
            and f.commands.order=="stay" and f.commands.commandSerial==9 and f.held==1
            and f.lifts==0 and history()=="" and R.status(actor,helper)=="down")
        return actor,helper,R.revision()
    end
    for _,case in ipairs({
        {"owner",function() f.disabled=true end},
        {"old record",function(a) f.entry={actor=a,id="sc-care",recruited=true,rescueLeg="right"} end},
        {"new actor",function() f.entry.actor=f.replacement end},
        {"avatar",function() f.localPlayer=f.replacement end},
        {"order",function() f.commands.commandSerial=10 end},
        {"player drift",function(_,p) p.getX=function() return 10.26 end end},
        {"patient drift",function(a) a.getY=function() return 10.51 end end},
        {"square",function(a) a.square=square(11,10,0) ground(a.square) end},
        {"wound",function(a) a.wound=0 end},
        {"changed leg",function() f.original.rescueLeg="left" end},
        {"lost visibility",function(a) a.square.blocked=true end},
        {"danger",function(a) a.square.fire=true end},
        {"helper overloaded",function(_,p) p.load=4 end},
        {"attack while sitting",function(a) a.owner="attack" end},
        {"reaction while sitting",function(a) a.owner="reaction" end},
        {"grapple while sitting",function(a) a.owner="grapple" end},
        {"native action",function() f.activity="active" end},
        {"late wall",function() f.wall=true end},
        {"hand busy",function(_,p) p.secondary={} end},
        {"support changed",function() f.left.wound=1 end},
        {"disabled help",function() f.temporary=true end},
        {"moving helper",function(_,p) p.moving=true end},
        {"hostility",function() f.commands.care.playerHostile=true end},
        {"cancel",function(_,p) p.cancel=true end},
        {"exile",function() f.exiled=true end},
        {"load",function() R.release() end},
        {"retire",function(a) R.release(a) end},
        {"gap",function() SC_TEST_CLOCK=SC_TEST_CLOCK+501 end},
        {"timeout",function() for i=1,10 do SC_TEST_CLOCK=SC_TEST_CLOCK+380 tick() end end},
    }) do
        x,h,rev=consent()
        case[2](x,h)
        f.unsettled=false
        tick()
        tick()
        check(history()=="decline:carry" and R.revision()>rev and f.posts==1 and f.original.rescueLeg
            and not R.linked(h) and not S.current(x) and f.lifts==(f.wall and 1 or 0),
            "pending revoked once "..case[1].." "..history())
    end
    x,h,rev=consent()
    denied("already waiting",busy,R.approve(x,h,"carry",nil,author))
    tick()
    check(R.revision()==rev and history()=="" and f.lifts==0,"wait for real seat")
    f.unsettled=false
    tick()
    check(R.revision()>rev and history()=="start:carry" and f.lifts==1 and R.linked(h)==x,
        "one approved lift on the original patient")
    for i=1,4 do tick() end
    check(history()=="start:carry,ready" and f.lifts==1,"ready only once")
    rev=R.revision()
    R.release()
    check(history()=="start:carry,ready,interrupted" and f.cleared=="all" and f.posts==2
        and R.revision()>rev and R.status(x,h)=="down","reset of active grip is no successful lowering")
    x,h=ordinary()
    x.wound=0
    f.left.wound,f.left.splint,f.left.factor=6,true,1
    local ok,_,side=R.offerCandidate(x,h,"help_walk")
    check(ok and side=="left" and clean(),"actual other leg, supported")
    check(R.approve(x,h,"help_walk",nil,author) and f.entry.rescueLeg=="left","left enrollment")
    f.left.factor=0
    tick()
    check(history()=="decline:help_walk" and not f.grip and R.status(x,h)=="down","lost treatment cancels only assistance")

    x,h=ordinary()
    x.splint,x.factor=true,1
    check(R.mark(x,"right"),"already marked injury")
    local old=f.held
    ok,_,side=R.offerCandidate(x,h,"help_walk")
    check(ok and not side and f.held==old and not f.grip and f.posts==1 and not ISTimedActionQueue.queues[h],
        "no new enrollment on a marked offer")
    rev=R.revision()
    check(R.approve(x,h,"help_walk",nil,author) and R.revision()>rev and f.posts==1 and history()=="start:help_walk",
        "already resting accepts immediately")
    tick()
    x.factor=0
    denied("cannot depart after losing support",changed,R.approve(x,h,"walk_with",f.target,author))
    x.factor=1
    denied("invalid destination square",destination,R.offerCandidate(x,h,"walk_with",x.square))
    denied("helper tile",destination,R.offerCandidate(x,h,"walk_with",h.square))
    local goal=f.target
    f.target=square(10,11,0)
    ground(f.target)
    local oldY=h.getY
    function h:getY() return 10.5166 end
    check(R.offerCandidate(x,h,"walk_with",f.target),"a slight turn preserves the adjacent square")
    function h:getY() return 10.4834 end
    f.target=square(10,22,0)
    ground(f.target)
    check(R.offerCandidate(x,h,"walk_with",f.target),"twelfth square measured from helper tile")
    f.target=square(10,23,0)
    ground(f.target)
    denied("thirteenth square",destination,R.offerCandidate(x,h,"walk_with",f.target))
    denied("direct thirteenth square",destination,R.walkWith(x,h,f.target))
    f.target,h.getY=goal,oldY
    f.target.fire=true
    denied("unsafe destination",destination,R.approve(x,h,"walk_with",f.target,author))
    f.target.fire=false
    f.target.glass=true
    denied("glass on a proposed walk",destination,R.offerCandidate(x,h,"walk_with",f.target))
    denied("glass on an accepted walk",destination,R.approve(x,h,"walk_with",f.target,author))
    f.target.glass=nil
    rev=R.revision()
    check(R.offerCandidate(x,h,"walk_with",f.target) and f.plans==0 and R.revision()==rev,
        "a destination offer cannot walk")
    check(R.approve(x,h,"walk_with",f.target,author) and f.plans==1 and R.revision()>rev,
        "one accepted native walk")
    local q=ISTimedActionQueue.getTimedActionQueue(h)
    h.path.result=BehaviorResult.Succeeded
    q.current:update()
    tick()
    tick()
    check(f.arrivals==1 and history()=="start:help_walk,ready,start:walk_with,arrived","arrival once")
    rev=R.revision()
    f.unsafe=true
    denied("refused landing", "UI_SC_Rescue_Landing",R.approve(x,h,"set_down",nil,author))
    check(f.grip and R.revision()==rev,"refusal keeps current session")
    f.unsafe=false
    check(R.approve(x,h,"set_down",nil,author) and R.revision()>rev,"approved stop")
    rev=R.revision()
    tick()
    tick()
    check(history()=="start:help_walk,ready,start:walk_with,arrived,start:set_down,released"
        and R.revision()>rev and f.posts==2 and not f.grip,"one full walk and normal release")
    x,h,rev=consent()
    f.unsettled=false
    check(R.act(x,h,"carry") and R.revision()>rev and history()=="decline:carry","manual action supersedes waiting")
    tick()
    check(f.lifts==1 and f.posts==1,"manual lift cannot duplicate on update")
    R.release(x)
    check(f.cleared==x,"clear just the given actor")
    x,h=ordinary()
    check(R.mark(x,"right") and R.approve(x,h,"carry",nil,author),"explicit marked carry")
    tick()
    check(R.approve(x,h,"set_down",nil,author),"begin lowering")
    R.release()
    check(history()=="start:carry,ready,start:set_down,interrupted","forced teardown is no completed release")
    -- A survival request takes precedence over an offer, even after native
    -- work has stopped. Exercise LF arbitration without spawning an attacker.
    do
        local function survival(actor,dispatch)
            return S.queueUrgent(actor,{ owner="decision",action="survival_reassess",
                priority=S.Priority.SURVIVAL,reason="survival_priority_waiting_for_owner",
                targetKey="actor:sc-care",dispatch=dispatch })
        end
        local patient,helper=consent()
        helper.load=4
        tick()
        check(history()=="decline:carry" and f.unsettled and f.posts==1 and f.lifts==0,
            "withdraw overload before seating finishes")
        helper.load,f.unsettled=2,false
        tick()
        check(history()=="decline:carry" and f.lifts==0 and not S.current(patient) and R.blocksMovement(patient),
            "unloading cannot restore the declined lift")

        patient,helper=ordinary()
        local requests=0
        f.activity="active"
        check(survival(patient,function() requests=requests+1 return true end)
            and S.urgentStatus(patient).state=="queued","survival waits for native activity")
        f.activity=nil
        local observed=f.recovered
        denied("survival gets first turn",busy,R.approve(patient,helper,"carry",nil,author))
        check(not f.entry.rescueLeg and f.posts==0 and f.recovered==observed and history()==""
            and requests==0 and S.update(patient) and requests==1,
            "only the supervisor dispatches the waiting response")

        -- Check the load again when the player clicks, then again before a
        -- second stretch. A heavy load never prevents a safe release.
        patient,helper=ordinary()
        helper.load=2
        check(R.offerCandidate(patient,helper,"carry"),"offer at the last permitted load")
        helper.load=4
        denied("too heavy for a fresh lift","UI_SC_Rescue_Load",R.offerCandidate(patient,helper,"carry"))
        denied("load changed before accepting","UI_SC_Rescue_Load",R.approve(patient,helper,"carry",nil,author))
        check(clean() and not ISTimedActionQueue.queues[helper],"late overload leaves the original order")
        helper.load,patient.splint,patient.factor=2,true,1
        check(R.mark(patient,"right") and R.approve(patient,helper,"help_walk",nil,author),"support after unloading")
        tick()
        check(R.offerCandidate(patient,helper,"walk_with",f.target),"offer another stretch")
        helper.load=3
        denied("too heavy to offer another stretch","UI_SC_Rescue_Load",R.offerCandidate(patient,helper,"walk_with",f.target))
        denied("load changed before walking","UI_SC_Rescue_Load",R.approve(patient,helper,"walk_with",f.target,author))
        check(f.plans==0 and R.linked(helper)==patient and history()=="start:help_walk,ready"
            and R.approve(patient,helper,"set_down",nil,author),"no new route and still able to stop")
        tick()
        check(f.releases==1 and not R.linked(helper) and not S.current(patient)
            and history()=="start:help_walk,ready,start:set_down,released","overloaded helper gets one release")

        -- Native eligibility loss during a walk returns interrupted. Ignore a
        -- late stock completion and let the same pair ask for help again.
        patient,helper=ordinary()
        patient.splint,patient.factor=true,1
        check(R.mark(patient,"right") and R.approve(patient,helper,"help_walk",nil,author),"new pair in contact")
        tick()
        check(R.approve(patient,helper,"walk_with",f.target,author),"start before impact")
        local q=ISTimedActionQueue.getTimedActionQueue(helper)
        local head=q.current
        f.phase="interrupted"
        tick()
        head.result=BehaviorResult.Succeeded
        head.onCompleteFunc(head.onCompleteArgs[1])
        tick()
        check(history()=="start:help_walk,ready,start:walk_with,interrupted" and f.releases==1 and f.stopped==1
            and not q.current and not helper.actions[1] and not helper.path.active and f.arrivals==0
            and f.posts==2 and not S.current(patient) and not R.linked(helper) and R.blocksMovement(patient)
            and patient.wound==18 and patient.splint and patient.factor==1,"impact cannot become an arrival")
        f.phase="ready"
        check(R.approve(patient,helper,"carry",nil,author),"same pair can try again after impact")
        tick()
        local released
        check(survival(patient,function()
            released=not f.grip and not R.linked(helper) and not S.peekOwner(patient) and f.releases==2
            return true
        end) and released,"release before survival dispatch")
        tick()
        tick()
        check(f.posts==3 and f.releases==2 and R.status(patient,helper)=="assisted" and not S.current(patient)
            and history()=="start:help_walk,ready,start:walk_with,interrupted,start:carry,ready,interrupted",
            "survival preemption leaves the same treated patient at rest")
    end
    x,h,rev=consent()
    R.bindOffers(nil)
    tick()
    check(history()=="decline:carry" and R.revision()>rev and f.lifts==0,"teardown discards pending approval")

    -- No add-on, host or registered handler. Only the card and the story
    -- ledger are doubles here. Exercise the normal permission and grip path.
    local ticket
    SC.RescueOffers = {
        story = function(row) ticket = row return true end,
        clear = function() ticket = nil end,
        update = function() end,
    }
    SC.FolkRescue = {
        trial = function() return f.trial end,
        joined = function(e,actor) return f.joined and e==f.entry and actor==x end,
        patient = function(e,actor) return e==f.entry and actor==x and e.factionId=="garage" end,
        willing = function(e,actor,player)
            return not f.objected and actor==x and player==h and e==f.entry and e.factionId=="garage"
        end,
    }
    function SC.Commands.postPatient(actor,e)
        if not SC.FolkRescue.patient(e,actor) or e.recruited then return false end
        f.commands.commandSerial=f.commands.commandSerial+1
        f.posts=f.posts+1
        return true
    end
    local function visit()
        x,h=ordinary()
        f.entry.recruited,f.entry.factionId=false,"garage"
        f.commands.recruited,f.commands.factionId,f.commands.order=false,"garage","faction_duty"
        x.wound,x.splint,x.factor=18,true,1
    end
    visit()
    f.objected=true
    check(not R.offerFolk(x,h,"carry") and not ticket,"refusal before a story offer")
    f.objected=false
    check(R.offerFolk(x,h,"carry") and ticket and not f.entry.rescueLeg and f.lifts==0,"wait for choice")
    check(not R.approve(x,h,"help_walk",nil,ticket),"the action cannot be swapped")
    f.entry.factionId="elsewhere"
    check(not R.approve(x,h,"carry",nil,ticket) and f.posts==0,"same actor changed group")
    visit()
    check(R.offerFolk(x,h,"carry") and R.approve(x,h,"carry",nil,ticket),"player chose carry")
    f.objected=true
    tick()
    check(f.posts==1 and f.lifts==0 and not R.linked(h) and R.blocksMovement(x),"withdrawn before lift")
    for _,action in ipairs({"carry","help_walk"}) do
        visit()
        check(R.offerFolk(x,h,action) and R.approve(x,h,action,nil,ticket) and f.lifts==0,"approved "..action)
        R.bindOffers(hooks)
        R.bindOffers(nil)
        tick()
        tick()
        check(R.linked(h)==x and R.status(x,h)==action and f.lifts==1 and not f.entry.recruited
            and f.commands.order=="faction_duty" and history()=="","independent story grip "..action)
        f.objected=true
        check(not R.walkWith(x,h,f.target) and not R.offerFolk(x,h,"set_down"),"no new suggestion after refusal")
        check(R.act(x,h,"set_down"),"always allow direct safe release")
        tick()
        check(not R.linked(h) and f.releases==1 and f.posts==2 and f.commands.order=="faction_duty"
            and f.entry.factionId=="garage" and not f.entry.recruited,"resident released on own duty")
    end
    x,h=ordinary()
    check(not R.offerFolk(x,h,"carry"),"ordinary recruit has no internal encounter authority")
    f.trial,f.joined=true,true
    check(not R.fullRecruit(f.entry),"a trial keeps the patient's status private")
    check(not R.offerFolk(x,h,"carry"),"provisional recruitment cannot authorize a grip")
    f.trial=false
    check(R.fullRecruit(f.entry),"a permanent recruit has public rescue options")
    f.entry.factionId="guest"
    check(not R.fullRecruit(f.entry),"a household patient stays private")
    f.entry.factionId=nil
    check(R.offerFolk(x,h,"carry") and not f.entry.rescueLeg,"permanent recruit still needs a choice")
    R.release()
    SC.FolkRescue,SC.RescueOffers=nil,nil
end

SC_TEST_REPORT="RESCUE_SERVICE_PASS checks="..checks
