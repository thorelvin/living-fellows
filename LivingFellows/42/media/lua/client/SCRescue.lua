-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.Rescue = SC.Rescue or {}
local Rescue = SC.Rescue
local session, repost, pending, offers
local revision = 0
-- A built-in encounter never borrows an add-on identity. Its single-use
-- permission stays bound to the person, action, group and selected square.
local folkKey = {}

local function bump()
    revision = revision + 1
end

function Rescue.revision() return revision end

local function dismiss(row)
    if row == pending then pending = nil bump() end
    if row.record.key ~= folkKey then
        SC.Call.checked("rescue", "declined", offers.declined, row.record, row.id, row.action, "changed")
    end
end

function Rescue.bindOffers(hooks)
    if pending and pending.record.key ~= folkKey and hooks ~= offers then dismiss(pending) end
    offers = hooks
end

local function progress(s, stage)
    if offers then SC.Call.checked("rescue", "progress", offers.progress, s, stage) end
end

-- A starting injury can require help even while the patient is awake.
-- Ordinary injuries and the emergency knockdown state remain independent.
local function registered(actor)
    local registry = SC.Registry
    local id = actor and registry and registry.idOf and registry.idOf(actor)
    local entry = id and registry.byId and registry.byId(id)
    if entry and entry.actor == actor then return entry end
end

-- A story may name the foot of the bed beside an injured recruit. Its
-- admission is optional. The clear seat remains the authoritative floor post.
local occupiedBeds = setmetatable({}, { __mode = "kv" })

local function bindBed(entry, point)
    local actor, u = entry.actor, SC.GameplayUtil
    if not entry.rescueLeg or not entry.recruited or entry.factionId or not entry.source or not entry.key
        or registered(actor) ~= entry or not SC.Actor.bindInjuryBed then return end
    local seat = u.squareOf(actor)
    if not seat or seat:getX() ~= point.x + 1 or seat:getY() ~= point.y or seat:getZ() ~= point.z then return end
    local tile = u.gridSquare(point.x, point.y, point.z)
    local objects = tile and tile:getObjects()
    if not objects then return end
    for index = 0, SC.NativeList.size(objects) - 1 do
        local foot = SC.NativeList.get(objects, index)
        local name = u.call(foot, "getSpriteName")
        if type(name) == "string" and #name > 0 and #name <= 128 and (not point.sprite or name == point.sprite)
            and SC.BedGeometry.sleepPriority(foot) == 1 then
            local pieces = SC.BedGeometry.segments(foot)
            if #pieces ~= 4 or SC.BedGeometry.occupant(foot, actor) then return end
            for _, piece in ipairs(pieces) do
                if SC.Downtime and SC.Downtime.bedReserved and SC.Downtime.bedReserved(piece, actor) then return end
            end
            if not SC.Actor.bindInjuryBed(actor, foot) then return end
            entry.patientBed = { x = point.x, y = point.y, z = point.z, sprite = name }
            for _, piece in ipairs(pieces) do occupiedBeds[piece] = actor end
            return
        end
    end
end

function Rescue.tryBed(entry, point)
    if point then SC.Call.checked("rescue", "story-bed", bindBed, entry, point) end
end

function Rescue.savedBed(source)
    local bed = source and source.patientBed
    if not bed or not source.rescueLeg or not source.recruited or type(bed) ~= "table"
        or getmetatable(bed) ~= nil or type(bed.sprite) ~= "string" or #bed.sprite < 1 or #bed.sprite > 128 then return end
    local point = SC.GroupDefinition.copyPoint({ x = bed.x, y = bed.y, z = bed.z })
    if point then point.sprite = bed.sprite end
    return point
end

-- Never rebuild a binding from a location alone. Retire it on the first
-- committed transfer, healing, displacement or missing piece.
function Rescue.currentBed(entry)
    if entry and entry.patientBed and (not entry.rescueLeg or not SC.Actor.hasInjuryBed(entry.actor)) then
        entry.patientBed = nil
    end
    return entry and entry.patientBed
end

function Rescue.bedOccupant(piece)
    local actor = occupiedBeds[piece]
    if actor then
        if Rescue.currentBed(registered(actor)) then return actor end
        occupiedBeds[piece] = nil
    end
end

-- Geometry accepts a patient lookup without depending on the rescue service.
SC.BedGeometry = SC.BedGeometry or {}
SC.BedGeometry.patientOn = Rescue.bedOccupant

function Rescue.onMattress(actor, tile)
    local point = Rescue.currentBed(registered(actor))
    return point and tile and tile:getZ() == point.z and tile:getX() == point.x
        and (tile:getY() == point.y or tile:getY() == point.y - 1) and SC.Actor.injuryOnBed(actor)
end

local function fracture(actor, side)
    local damage = actor:getBodyDamage()
    local part = damage and damage:getBodyPart(side == "right" and BodyPartType.LowerLeg_R or BodyPartType.LowerLeg_L)
    if part then return part:getFractureTime(), part:isSplint() and part:getSplintFactor() > 0 end
end

local function occupied(actor, entry, preview)
    local id = entry.id
    local supervisor = SC.ActionSupervisor
    local urgent = supervisor and supervisor.urgentStatus(actor)
    if supervisor and supervisor.peekOwner(actor) or urgent and urgent.state == "queued"
        or not preview and SC.NativeActions and SC.NativeActions.activityStatus(actor) ~= "none"
        or SC.LadderNavigation and SC.LadderNavigation.status(actor)
        or SC.Expedition and SC.Expedition.isMember(actor)
        or SC.PeopleEscort and SC.PeopleEscort.isEscorted(entry)
        or SC.CompanionLife and (SC.CompanionLife.ownsDeparture(entry) or SC.CompanionLife.ownsTurning(entry))
        or SC.AddonScenes and SC.AddonScenes.hasPerson(id)
        or not preview and SC.Positioning and SC.Positioning.activeConversation(actor)
        or SC.Logistics and SC.Logistics.busy(actor)
        or SC.PickupService and SC.PickupService.ownsInventory(id)
        or SC.VehicleHotwire and SC.VehicleHotwire.active(actor)
        or SC.Driving and SC.Driving.ownsControl(actor) then return true end
    if preview then
        -- Full status can end a stale animation or call a conversation callback.
        local posing = SC.Positioning and SC.Positioning.debug(actor)
        local native = SC.NativeActions
        if posing and posing.conversation or native and (native.visualToken(actor)
            or native.workKind(actor) or select(2, native.needsStatus(actor))) then return true end
    end
    local downtime = SC.Downtime and SC.Downtime.peek(actor)
    local loot = SC.Encounter and SC.Encounter.peek(actor)
    local needs = SC.Needs and SC.Needs.peek(actor)
    if downtime and downtime.active or loot and loot.task or needs and needs.tinReturn then return true end
    local field = SC.FieldWork and SC.FieldWork.export()
    return field and (field.pendingAxeReturns[id] or field.active and field.active.workers[id])
end

-- Call again after setting the patient down on stable ground. Only an
-- already marked patient may be posted this way, never a player's order.
local function post(actor, entry)
    if actor:isDead() or actor:getVehicle()
        or SC.Medical and SC.Medical.isDowned(actor)
        or occupied(actor, entry) then return false end
    return SC.Commands.postPatient(actor, entry)
end

function Rescue.post(actor)
    local entry = registered(actor)
    if not entry or not entry.rescueLeg then return false end
    local called, posted = pcall(post, actor, entry)
    if not called or posted ~= true then return false end
    Rescue.mobility(actor)
    if SC.CompanionControl and SC.CompanionControl.interruptPatient then
        SC.Call.checked("rescue", "interrupt-move", SC.CompanionControl.interruptPatient, actor)
    end
    return true
end

local function enrolled(entry, actor)
    if entry.recruited == true then return not entry.factionId end
    return SC.FolkRescue and SC.FolkRescue.patient(entry, actor) == true
end

-- A temporary recruit can retain an injury post while the household still
-- owns the patient. The same rule governs requests and public status reads.
function Rescue.fullRecruit(entry)
    local folk = SC.FolkRescue
    return entry.recruited == true and not entry.factionId and not (folk and folk.trial(entry))
end

local function mayHelp(entry, actor, player)
    if entry.recruited == true then return Rescue.fullRecruit(entry) end
    local folk = SC.FolkRescue
    return folk and folk.willing(entry, actor, player) == true
end

local function mark(actor, side, story)
    local entry = registered(actor)
    if not entry or entry.rescueLeg or not entry.recruited and not story then return false end
    if side ~= "right" and side ~= "left" then return false end
    local ok, time = pcall(fracture, actor, side)
    if not ok or type(time) ~= "number" or not (time > 0 and time < math.huge) then return false end
    entry.rescueLeg = side
    if not Rescue.post(actor) then entry.rescueLeg = nil return false end
    return true
end

function Rescue.mark(actor, side)
    return mark(actor, side, false)
end

function Rescue.blocksMovement(actor)
    local registry = SC.Registry
    return registry ~= nil and registry.blocksMovement ~= nil and registry.blocksMovement(actor)
end

function Rescue.mobility(actor)
    local entry = registered(actor)
    if not entry or not entry.rescueLeg then return "independent" end
    local ok, time, supported = pcall(fracture, actor, entry.rescueLeg)
    if not ok or not time then return "down" end
    if time <= 0 then
        if session and session.actor == actor then return "down" end
        if SC.PatientCare then SC.PatientCare.remember(entry) end
        entry.rescueLeg, entry.patientBed = nil, nil
        return "independent"
    end
    if SC.Actor and SC.Actor.holdInjury then SC.Actor.holdInjury(actor, entry.rescueLeg == "right") end
    return supported and "assisted" or "down"
end

-- Links last only for the local player's current interaction. Saves contain
-- the patient's injury and a checked resting place, never a path or a grip.
local changed = "UI_SC_Context_Changed"
local busy = "UI_SC_Rescue_Busy"
local wait = "UI_SC_Rescue_Wait"
local landing = "UI_SC_Rescue_Landing"
local closer = "UI_SC_Rescue_MoveCloser"
local destination = "UI_SC_Rescue_Destination"

local function active(actor, player)
    local entry = registered(actor)
    if entry and entry.rescueLeg and enrolled(entry, actor) and SC.Registry.isActive(actor, entry.id)
        and player and player ~= actor and getSpecificPlayer(0) == player then return entry end
end

local function matches(s, actor, player)
    return s and s.actor == actor and s.player == player and s.entry == active(actor, player)
        and SC.ActionSupervisor.isCurrent(s.token)
end

function Rescue.atRest(actor)
    local entry = registered(actor)
    if not entry or not entry.rescueLeg or not SC.Registry.isActive(actor, entry.id)
        or session and session.actor == actor or pending and pending.actor == actor
        or repost and repost.actor == actor then return false end
    local q = actor:getCurrentSquare()
    return q ~= nil and not q:HasStairs() and q:TreatAsSolidFloor() and q:getZ() == actor:getZ()
        and not actor:isMoving() and not actor:isDead() and SC.Actor.injuryAtRest(actor) == true
end

function Rescue.linked(player)
    if session and matches(session, session.actor, player) then return session.actor end
end

local function status(actor, player)
    local entry = active(actor, player)
    if not entry or actor:isDead() then return nil end
    local time, splinted = fracture(actor, entry.rescueLeg)
    if not time or not (time > 0) then return nil end
    if matches(session, actor, player) then return session.mode end
    return splinted and "assisted" or "down"
end

function Rescue.status(actor, player)
    if not Rescue.blocksMovement(actor) then return nil end
    local ok, value = pcall(status, actor, player)
    if ok then return value end
end

function Rescue.savePosition(record, actor)
    local s = session
    local linked = s ~= nil and (s.actor == actor or s.entry == record)
    if linked then
        if record ~= s.entry or not matches(s, actor, s.player) then return nil, "no safe landing" end
        if SC.Actor.canSavePatient(actor, s.player) then
            return { x = actor:getX(), y = actor:getY(), z = actor:getZ() }
        end
    elseif not record.rescueLeg or not SC.Actor.pendingPatientPost(actor) then
        return nil
    end
    local player = getSpecificPlayer(0)
    if record == active(actor, player) then
        local point = SC.Actor.patientPost(actor, player, linked)
        if point then return point, nil, true end
    end
    return nil, "no safe landing"
end

-- An obstructed landing can retain the patient's latest care and possessions
-- in a world save. The bridge must still own this grip or its interruption.
-- This point never authorizes a live move or release.
function Rescue.dormantPosition(record, actor)
    local player = getSpecificPlayer(0)
    if not record or record ~= active(actor, player) then return nil end
    local side = record.rescueLeg
    if side ~= "left" and side ~= "right" then return nil end
    local s = session
    local linked = s ~= nil and (s.actor == actor or s.entry == record)
    if linked then
        if not matches(s, actor, player) then return nil end
    elseif not SC.Actor.pendingPatientPost(actor) or SC.ActionSupervisor and SC.ActionSupervisor.peekOwner(actor) then
        return nil
    end
    local time = fracture(actor, side)
    if type(time) ~= "number" or not (time > 0 and time < math.huge) then return nil end
    return SC.Actor.dormantPatientPost(actor, player, linked, side == "right")
end

local function idle(player, preview)
    if not player:getCharacterActions():isEmpty() or player:getTimedActionToRetrigger() then return false end
    if ISTimedActionQueue then
        local q
        if preview then q = ISTimedActionQueue.queues[player]
        else q = ISTimedActionQueue.getTimedActionQueue(player) end
        if q and (q.current or #q.queue > 0) then return false end
    end
    return not player:isPlayerMoving() and not player:getPathFindBehavior2():isMovingUsingPathFind()
end

-- Match the stock exercise thresholds. Both levels describe the helper.
local function effort(player)
    local moodles = player:getMoodles()
    local breath = moodles:getMoodleLevel(MoodleType.ENDURANCE)
    local load = moodles:getMoodleLevel(MoodleType.HEAVY_LOAD)
    if type(breath) ~= "number" or breath < 0 or breath > 4 or breath ~= math.floor(breath)
        or type(load) ~= "number" or load < 0 or load > 4 or load ~= math.floor(load) then return changed end
    if breath > 2 then return "UI_SC_Rescue_Rest" end
    if load > 2 then return "UI_SC_Rescue_Load" end
end

local function available(actor, player, action, preview, enrolling)
    local mode = enrolling or status(actor, player)
    if not mode or player:isDead() then return false, changed end
    if action == "set_down" then
        if not matches(session, actor, player) then return false, changed end
        if not session.ready or session.lowering then return false, wait end
        if session.walk or not idle(player, preview) then return false, landing end
        return true
    end
    if action ~= "carry" and (action ~= "help_walk" or mode ~= "assisted") then return false, changed end
    if not enrolling and not mayHelp(registered(actor), actor, player) then return false, changed end
    if session or actor:isAsleep() or player:isAsleep() or actor:getVehicle() or player:getVehicle()
        or SC.Medical and SC.Medical.isDowned(actor) then return false, busy end
    local a, p = actor:getCurrentSquare(), player:getCurrentSquare()
    if not a or not p or a:getZ() ~= p:getZ() or math.abs(a:getX()-p:getX()) > 1
        or math.abs(a:getY()-p:getY()) > 1 or player:DistTo(actor) > 1.9 then return false, closer end
    -- A fresh lift needs a real resting spot distinct from the helper.
    -- A patient interrupted en route can still use the existing native post.
    if a == p and not SC.Actor.pendingPatientPost(actor) then return false, closer end
    if actor:getPrimaryHandItem() or actor:getSecondaryHandItem() or player:getPrimaryHandItem()
        or player:getSecondaryHandItem() then return false, "UI_SC_Rescue_FreeHands" end
    local reason = effort(player)
    if reason then return false, reason end
    if not enrolling and not SC.Actor.injuryAtRest(actor) then return false, wait end
    if SC.Commands.isTemporaryStay(actor) or not idle(player, preview) or not actor:getCharacterActions():isEmpty()
        or occupied(actor, registered(actor), preview) then return false, busy end
    return true
end

function Rescue.available(actor, player, action)
    local ok, allowed, reason = pcall(available, actor, player, action)
    if not ok then return false, changed end
    return allowed, reason
end

local function ownsWalk(s)
    local action = s.walk
    if not action or not action.action then return false end
    local queue = ISTimedActionQueue.getTimedActionQueue(s.player)
    local native = s.player:getCharacterActions()
    return queue == s.queue and queue.current == action and queue.queue[1] == action
        and native:size() > 0 and native:get(0) == action.action
end

local function stopWalk(s)
    if not s.arrived and ownsWalk(s) then s.walk:forceStop() end
end

local function finish(s, reason, cancelled, natural)
    if s ~= session then return end
    session = nil
    bump()
    local stopped = pcall(stopWalk, s)
    local ok, ended = pcall(SC.Actor.releasePatient, s.actor, s.player)
    if not cancelled and SC.ActionSupervisor.isCurrent(s.token) then
        SC.ActionSupervisor.complete(s.token, reason)
    end
    if cancelled then
        -- The supervisor removes its token after the cancellation callback.
        repost = s
    elseif s.entry == registered(s.actor) and not Rescue.post(s.actor) then
        Rescue.mobility(s.actor)
    end
    if not stopped or not ok or ended ~= true or reason == "cleanup_failed" then
        SC.Diagnostics.report("rescue", s.entry.id, "release failed", tostring(reason))
    end
    progress(s, natural and s.lowering and reason == "released" and stopped and ok and ended == true
        and "released" or "interrupted")
end

local function cancel(actor, reason, token)
    if session and session.actor == actor and session.token == token then
        finish(session, reason, true)
    end
    return true
end

local function start(actor, player, mode)
    local supervisor = SC.ActionSupervisor
    local entry = registered(actor)
    local token = supervisor.begin(actor, {
        owner = "rescue", action = mode, priority = supervisor.Priority.PLAYER,
        phase = "approaching", targetKey = entry.id, ignoreRetry = true,
        deadlines = { approaching = 0 }, onCancel = cancel,
    })
    if not token then return false, busy end
    local s = { actor = actor, player = player, mode = mode, token = token, entry = entry }
    local ok, result = pcall(SC.Actor.liftPatient, actor, player, mode == "help_walk")
    if not ok or result ~= "lifting" then
        supervisor.complete(token, "lift_unavailable")
        return false, closer, result
    end
    entry.patientBed = nil
    session = s
    bump()
    if pending then dismiss(pending) end
    return true
end

function Rescue.act(actor, player, action)
    local ok, reason = Rescue.available(actor, player, action)
    if not ok then return false, reason end
    if action ~= "set_down" then return start(actor, player, action) end
    local started, lowered = pcall(SC.Actor.lowerPatient, actor, player)
    if not started or not lowered then return false, landing end
    session.lowering, session.ready = true, false
    bump()
    return true
end

local function arrived(s)
    if session == s and s.walk and s.walk.result == BehaviorResult.Succeeded then s.arrived = true end
end

local function flat(q)
    return q and q:getChunk() and q:TreatAsSolidFloor() and not q:HasStairs()
        and not q:haveFire() and q:getBrokenGlass() == nil and not q:isSolid() and not q:isSolidTrans()
        and getCell():getGridSquare(q:getX(), q:getY(), q:getZ()) == q
end

local function walkTarget(actor, player, square)
    if square == actor:getCurrentSquare() or not flat(square) or square:getZ() ~= player:getZ() then return false end
    -- A small shift when turning to treat the patient must not hide the next square.
    local dx, dy = square:getX() - math.floor(player:getX()), square:getY() - math.floor(player:getY())
    local distance2 = dx*dx + dy*dy
    return distance2 >= 1 and distance2 <= 144
end

local function walk(s, square, turned)
    if not idle(s.player) or s.walk then return false end
    -- The pair turns on the spot first. advance starts the walk afterwards.
    if not turned and SC.Actor.facePatient(s.actor, s.player, square:getX() + .5, square:getY() + .5,
        square:getZ()) == true then
        s.facing, s.ready = square, false
        return true
    end
    if not ISTimedActionQueue then require "TimedActions/ISTimedActionQueue" end
    if not ISWalkToTimedAction then require "TimedActions/WalkToTimedAction" end
    local x, y, z = square:getX(), square:getY(), square:getZ()
    local action = ISWalkToTimedAction:new(s.player, square)
    action:setOnComplete(arrived, s)
    local queue = ISTimedActionQueue.getTimedActionQueue(s.player)
    if not SC.Actor.walkPatient(s.actor, s.player, x + .5, y + .5, z) then return false end
    s.walk, s.queue, s.arrived = action, queue, false
    return ISTimedActionQueue.add(action) == queue and ownsWalk(s)
end

function Rescue.walkWith(actor, player, square)
    local s = session
    if not matches(s, actor, player) or s.mode ~= "help_walk" then return false, changed end
    if not s.ready or s.lowering or s.walk then return false, wait end
    if not mayHelp(s.entry, actor, player) then return false, changed end
    local read, reason = pcall(effort, player)
    if not read then return false, changed end
    if reason then return false, reason end
    local checked, safe = pcall(walkTarget, actor, player, square)
    if not checked or not safe then return false, destination end
    local ok, started = pcall(walk, s, square)
    if ok and started then bump() return true end
    if not ok or s.walk then finish(s, "walk_failed") end
    return false, destination
end

-- Looking at a request must not expire a conversation, consume a pending
-- action result, create a stock queue, call mobility or change the patient's order.
local function eligiblePatient(actor, player)
    local entry = registered(actor)
    if not entry or not SC.Registry.isActive(actor, entry.id)
        or not player or player == actor or getSpecificPlayer(0) ~= player
        or player:isDead() or actor:isDead() then return nil end
    local state = SC.Commands.peekExisting(actor)
    local care = state and state.care
    if not state or (state.recruited == true) ~= (entry.recruited == true)
        or state.factionId ~= entry.factionId or not mayHelp(entry, actor, player) or type(care) ~= "table"
        or care.playerHostile or care.playerFightToDeath or care.playerCeasefire then return nil end
    return entry, state
end

-- This service owns a single leg. A second fracture must not be ignored.
local function singleLeg(actor)
    local l, ls = fracture(actor, "left")
    local r, rs = fracture(actor, "right")
    if type(l) ~= "number" or type(r) ~= "number" or not (l < math.huge and r < math.huge) then return end
    if l > 0 and r == 0 then return "left", ls end
    if r > 0 and l == 0 then return "right", rs end
end

local function enrollment(actor, player, action, state)
    local side, splinted = singleLeg(actor)
    if not side or action == "help_walk" and not splinted then return false, changed end
    local canPost = state.recruited and (state.order == "follow" or state.order == "regroup"
        or state.order == "stay" or state.order == "guard") or state.factionId and state.order == "faction_duty"
    if not canPost
        or state.expeditionMember or state.followCarSqlId or state.workTarget or state.pendingInteraction
        or state.tacticalTarget or type(state.commandSerial) ~= "number" or state.commandSerial < 0
        or state.commandSerial > 9999998 or state.commandSerial ~= math.floor(state.commandSerial)
        or actor:isMoving() or actor:getPath2() or actor:hasPendingMovement()
        or actor:getCompanionMovementOwner() ~= "none" or actor:isCompanionTacticalMovement()
        or SC.CompanionControl and SC.CompanionControl.onErrand(actor) then return false, busy end
    local a, p = actor:getCurrentSquare(), player:getCurrentSquare()
    local dx, dy = player:getX() - actor:getX(), player:getY() - actor:getY()
    local gap = dx * dx + dy * dy
    if not flat(a) or not flat(p) or a == p or a:getZ() ~= p:getZ()
        or a:getZ() ~= actor:getZ() or p:getZ() ~= player:getZ()
        or a:getX() ~= math.floor(actor:getX()) or a:getY() ~= math.floor(actor:getY())
        or p:getX() ~= math.floor(player:getX()) or p:getY() ~= math.floor(player:getY())
        or a:isBlockedTo(p) or p:isBlockedTo(a)
        or a:isWindowTo(p) or a:isHoppableTo(p) or not (gap <= 2.25 and gap >= .25) then return false, closer end
    local ok, why = available(actor, player, action, true, splinted and "assisted" or "down")
    if not ok then return false, why end
    return true, nil, side
end

local function candidate(actor, player, action, square, seating)
    if pending and pending ~= seating or repost then return false, busy end
    local entry, state = eligiblePatient(actor, player)
    if not entry or (action == "walk_with") ~= (square ~= nil) then return false, changed end
    if action == "walk_with" then
        if not matches(session, actor, player) or session.mode ~= "help_walk" then return false, changed end
        local time, splinted = fracture(actor, entry.rescueLeg)
        if not splinted or not (time > 0 and time < math.huge) then return false, changed end
        if not session.ready or session.lowering or session.walk or not idle(player, true) then return false, wait end
        local reason = effort(player)
        if reason then return false, reason end
        if not walkTarget(actor, player, square) then return false, destination end
        return true
    end
    if action == "set_down" then return available(actor, player, action, true) end
    if action ~= "carry" and action ~= "help_walk" then return false, changed end
    if not entry.rescueLeg or seating then return enrollment(actor, player, action, state) end
    return available(actor, player, action, true)
end

function Rescue.offerCandidate(actor, player, action, square)
    local ok, result, why, side = pcall(candidate, actor, player, action, square)
    if not ok then return false, changed end
    return result, why, side
end

local function samePosition(a, old)
    return a:getCurrentSquare() == old.square and a:getX() == old.x and a:getY() == old.y and a:getZ() == old.z
end

local function position(a)
    return { square = a:getCurrentSquare(), x = a:getX(), y = a:getY(), z = a:getZ() }
end

local function folkReady(request)
    if not request or request.key ~= folkKey or request.world ~= SC.State then return false end
    local actor, player, entry = request.actor, request.player, request.entry
    if not entry or registered(actor) ~= entry or request.id ~= entry.id
        or request.factionId ~= entry.factionId or request.recruited ~= entry.recruited
        or getSpecificPlayer(0) ~= player or not SC.Registry.isActive(actor, entry.id)
        or not SC.FolkRescue or not mayHelp(entry, actor, player) then return false end
    return entry.recruited ~= true or SC.FolkRescue.joined(entry, actor) == true
end

-- Only for built-in encounters. A menu or story beat may suggest an action.
-- Recheck the same person's consent again on the click and after sitting.
function Rescue.offerFolk(actor, player, action, square)
    local entry, ui = registered(actor), SC.RescueOffers
    if not entry or not ui then return false, changed end
    local request = { key = folkKey, world = SC.State, actor = actor, player = player,
        id = entry.id, entry = entry, recruited = entry.recruited, factionId = entry.factionId,
        action = action, square = square, ready = folkReady }
    local ok, ready = pcall(folkReady, request)
    if not ok or not ready then return false, changed end
    local shown, reason = ui.story(request)
    if shown then return true end
    if reason == "rescue_busy" then return false, busy end
    if reason and reason:sub(1, 6) == "UI_SC_" then return false, reason end
    return false, changed
end

local function authorized(record, id, actor, player, action, square)
    if not record or SC.BaseLife and SC.BaseLife.restriction(id) == "exiled" then return false end
    if record.key == folkKey then
        return record.actor == actor and record.player == player and record.action == action
            and record.square == square and record.id == id and folkReady(record)
    end
    local entry = registered(actor)
    return entry and entry.recruited == true and offers and offers.authorized(record) == true
end

local function started(record, id, action)
    if record.key ~= folkKey then SC.Call.checked("rescue", "started", offers.started, record, id, action) end
end

local function accept(actor, player, action, square, record)
    local ok, why, side = candidate(actor, player, action, square)
    if not ok then return false, why end
    local entry = registered(actor)
    if not authorized(record, entry.id, actor, player, action, square) then return false, changed end
    if side then
        local now = getTimestampMs()
        if not (now >= 0 and now < math.huge) then return false, changed end
        local row = { actor = actor, player = player, entry = entry, id = entry.id, action = action,
            record = record, side = side, patient = position(actor), helper = position(player),
            serial = SC.Commands.peekExisting(actor).commandSerial + 1, at = now, last = now }
        if not mark(actor, side, record.key == folkKey) then return false, busy end
        pending = row
        bump()
        return true, wait
    end
    if action == "walk_with" then ok, why = Rescue.walkWith(actor, player, square)
    else ok, why = Rescue.act(actor, player, action) end
    if ok then started(record, entry.id, action) end
    return ok, why
end

-- Called once by the LF confirmation control, never by the add-on request.
function Rescue.approve(actor, player, action, square, record)
    local ok, accepted, why = pcall(accept, actor, player, action, square, record)
    if not ok then return false, changed end
    return accepted, why
end

-- One short, live-only wait for the native seat to settle. Lose the offer
-- on interruption, never the fracture, the movement protection or the post.
local function resume(row)
    local now = getTimestampMs()
    local actor, player = row.actor, row.player
    if not (now >= row.last and now - row.last <= 500 and now - row.at <= 4000)
        or not authorized(row.record, row.id, actor, player, row.action) or player:pressedCancelAction()
        or registered(actor) ~= row.entry or row.entry.id ~= row.id or row.entry.rescueLeg ~= row.side
        or not samePosition(actor, row.patient) or not samePosition(player, row.helper) then return false end
    row.last = now
    local state = SC.Commands.peekExisting(actor)
    local order = row.entry.recruited and "stay" or "faction_duty"
    if not state or state.commandSerial ~= row.serial or state.order ~= order then return false end
    local ok, _, side = candidate(actor, player, row.action, nil, row)
    if not ok or side ~= row.side then return false end
    if now == row.at or not SC.Actor.injuryAtRest(actor) then return true end
    if pending ~= row then return false end
    pending = nil
    bump()
    if not Rescue.act(actor, player, row.action) then return false end
    started(row.record, row.id, row.action)
    return true
end

-- A tired helper may still need to reach a landing. Leave the grip,
-- path and checked set-down alone. Warn at most once per session.
local function warnHelper(s)
    local now = getTimestampMs()
    if s.nextEffort and now < s.nextEffort then return end
    s.nextEffort = now + 1000
    local reason = effort(s.player)
    if reason and reason ~= changed then
        s.warned = true
        s.player:setHaloNote(getText("UI_SC_Rescue_Pause"))
    end
end

local function advance(s)
    if not matches(s, s.actor, s.player) or s.player:pressedCancelAction() then return "interrupted" end
    local completedWalk = s.walk and s.arrived
    if s.walk then
        if s.arrived then
            if not SC.Actor.finishPatientWalk(s.actor, s.player) then return "walk_failed" end
            s.walk, s.queue, s.arrived = nil, nil, nil
        elseif not ownsWalk(s) then return "walk_cancelled" end
    end
    local state = SC.Actor.supportPatient(s.actor, s.player)
    if state ~= "ready" and state ~= "busy" then return state or "interrupted" end
    s.ready = state == "ready"
    if s.ready and s.facing then
        local square = s.facing
        s.facing = nil
        if effort(s.player) or not walkTarget(s.actor, s.player, square) or not walk(s, square, true) then
            return "walk_failed"
        end
    end
    if s.ready and not s.lowering and not s.warned then pcall(warnHelper, s) end
    if not SC.ActionSupervisor.progress(s.token, state) then return "interrupted" end
    if completedWalk then
        progress(s, "arrived")
    elseif s.ready and not s.lowering and not s.reportedReady then
        s.reportedReady = true
        progress(s, "ready")
    end
end

local function update()
    if pending then
        local row = pending
        local ok, valid = pcall(resume, row)
        if not ok or not valid then dismiss(row) end
        return
    end
    if repost then
        local s = repost
        repost = nil
        if s.entry == registered(s.actor) and not session then Rescue.post(s.actor) end
    end
    local s = session
    if not s then return end
    local ok, reason = pcall(advance, s)
    if not ok or reason then
        finish(s, ok and reason or "update_failed", false, ok)
        if not ok then SC.Diagnostics.report("rescue", s.entry.id, "update failed", tostring(reason)) end
        if reason ~= "released" and getText then
            pcall(function() s.player:setHaloNote(getText("UI_SC_Rescue_Interrupted")) end)
        end
    end
end

function Rescue.update()
    update()
    local controls = SC.RescueOffers or offers
    if controls then SC.Call.checked("rescue", "update", controls.update) end
end

function Rescue.release(actor)
    if pending and (not actor or pending.actor == actor or pending.player == actor) then dismiss(pending) end
    if repost and (not actor or repost.actor == actor) then repost = nil end
    if session and (not actor or session.actor == actor) then finish(session, "released") end
    if SC.RescueOffers then SC.Call.checked("rescue", "close", SC.RescueOffers.clear, actor) end
    if offers then SC.Call.checked("rescue", "clear", offers.clear, actor) end
end

return Rescue
