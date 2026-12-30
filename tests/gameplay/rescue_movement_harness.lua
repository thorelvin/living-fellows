-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local C, R = SC.Commands, SC.Rescue
local S, N = SC.ActionSupervisor, SC.Navigation
local checks = 0
local function check(ok, message)
    checks = checks + 1
    if not ok then error("rescue movement " .. checks .. " " .. message) end
end

BodyPartType = { LowerLeg_R = "right leg", LowerLeg_L = "left leg" }
local moves, downed = 0, 0
check(SC.Actor._setProviderForTests({
    testOnly = true,
    isActor = function(_, actor) return actor.__class == "IsoSurvivor" end,
    validate = function() return true end,
    move = function(_, actor) moves = moves + 1 actor.moving = true return true end,
    path = function(_, actor) moves = moves + 1 actor.moving = true return true end,
    stop = function(_, actor)
        if actor.stopDenied then return false end
        actor.moving = false
        return true
    end,
    setDowned = function() downed = downed + 1 return true end,
}), "test provider")

local squares, geometryReads = {}, 0
local function square(x, y, z)
    local key = x .. ":" .. y .. ":" .. z
    if not squares[key] then
        local q = { x = x, y = y, z = z }
        function q:getX() geometryReads = geometryReads + 1 return self.x end
        function q:getY() return self.y end
        function q:getZ() return self.z end
        function q:isFree() return true end
        function q:TreatAsSolidFloor() return true end
        function q:isBlockedTo() return false end
        squares[key] = q
    end
    return squares[key]
end
local cell = {}
function cell:getGridSquare(x, y, z) geometryReads = geometryReads + 1 return square(x, y, z) end
function getCell() return cell end

local function actor(x, id)
    local leg = { time = 30, splint = false, factor = 0 }
    function leg:getFractureTime() return self.time end
    function leg:isSplint() return self.splint end
    function leg:getSplintFactor() return self.factor end
    local damage = {}
    function damage:getBodyPart(part)
        if part == BodyPartType.LowerLeg_R then return leg end
    end
    local a = { __class = id and "IsoSurvivor" or "IsoPlayer", data = {}, id = id, leg = leg }
    function a:getModData() return self.data end
    function a:getX() return (self.at or x) + 0.5 end
    function a:isMoving() return self.moving == true end
    function a:hasPendingMovement() return self.moving == true end
    function a:getY() return 10.5 end
    function a:getZ() return 0 end
    function a:getSquare() return square(self.at or x, 10, 0) end
    function a:getCurrentSquare() return self:getSquare() end
    function a:getBodyDamage() return damage end
    function a:isDead() return self.dead == true end
    function a:getVehicle() return self.car end
    if id then
        local record, reason = SC.Registry.register(a, { id = id, recruited = true,
            state = { group = "Alpha", order = { current = "follow", commandSerial = 1 } } })
        check(record and record.actor == a, "registered " .. tostring(reason))
    end
    return a
end

local player = actor(11)
function getSpecificPlayer(index) if index == 0 then return player end end
local a, b = actor(10, "sc-rescue-a"), actor(12, "sc-rescue-b")
local target = { x = 14, y = 10, z = 0 }
local addon = { id = "qa:walk", groupable = true }
local calls, hook = 0, nil
SC.OrderRegistry.bindAddonOrders({
    resolve = function(cmd) if cmd == addon.id then return addon end end,
    prepare = function(_, id)
        calls = calls + 1
        if hook then hook(id) end
        return { anchor = target, order = addon.id }
    end,
    isRegistered = function(id) return id == addon.id end,
    copyIntent = function(_, intent) return intent end,
})

local function fingerprint(value)
    local state = C.peek(value)
    return table.concat({ tostring(state.order), tostring(state.commandSerial),
        tostring(value.data.SC_Order), tostring(value.data.SC_CommandSerial),
        tostring(state.anchor), tostring(C.pendingBaseOrder(value)) }, "|")
end
local function refused(name, run, group, expected)
    local first, second, before, prepared = fingerprint(a), fingerprint(b), moves, calls
    local ok, why, rows = run()
    check(ok == false and why == "cannot_walk", name .. " refused " .. tostring(why))
    if group then check(type(rows) == "table" and #rows == 0, name .. " empty result") end
    check(fingerprint(a) == first and moves == before, name .. " affected teammate or moved patient")
    if expected then check(R.blocksMovement(b) and C.peek(b).order == "stay", name .. " replaced patient post")
    else check(fingerprint(b) == second, name .. " changed patient order") end
    check(calls == prepared + (expected or 0), name .. " callback count")
end
local function single(command)
    return function() return C.issue(b.id, command, target, player) end
end
local vehicle = {}
local function group(command)
    return function()
        return C.issue(a.id, command, { scope = "group", group = "Alpha", vehicle = vehicle }, player)
    end
end
local function heal()
    b.leg.time = 0
    check(R.mobility(b) == "independent" and not R.blocksMovement(b), "healed independently")
    b.leg.time, b.leg.splint, b.leg.factor = 30, false, 0
end

check(not R.mark(player, "right") and not R.mark(b, "left"), "only the exact recruited patient and injured leg")
b.car = vehicle
check(not R.mark(b, "right") and not R.blocksMovement(b), "reject seated patient")
b.car, b.dead = nil, true
check(not R.mark(b, "right") and not R.blocksMovement(b), "reject dead patient")
b.dead, b.leg.time = false, 0
check(not R.mark(b, "right") and not R.blocksMovement(b), "no fracture")
b.leg.time = 30
check(not R.blocksMovement(a) and R.mobility(a) == "independent", "ordinary fracture stays ordinary")
do
    local downtime, output = SC.Downtime, print
    local called, warnings = 0, 0
    SC.Downtime = { cancel = function()
        called = called + 1
        return false
    end }
    print = function(message)
        if tostring(message):find("command-downtime failed", 1, true) then warnings = warnings + 1 end
    end
    local ok = C.issue(a.id, "regroup", nil, player)
    SC.Downtime, print = downtime, output
    check(ok and called > 0 and warnings == 0, "new order with no downtime to stop")
end
check(C.peek(a).group == "Alpha" and C.peek(b).group == "Alpha", "shared team")
check(R.mark(b, "right") and R.mobility(b) == "down" and R.blocksMovement(b), "marked down")
for _, command in ipairs({ "follow", "stay", "cautious_follow", "guard", "regroup", "retreat",
        "move_to", "assign_follow_car", "base_duty", "set_base_role", "cook_meal", "assign_objective",
        "designate_target", "avoid_target", "check_room", "open_door", "close_door", "barricade",
        "remove_barricade", "force_open", "dismantle", "board_vehicle", "exit_vehicle",
        "hotwire_vehicle", "dismiss", "send_away", "recruit", addon.id }) do
    refused("direct " .. command, single(command))
end
refused("resume duty", function() return C.resumeBaseDutyIfUnchanged(b.id, C.peek(b).commandSerial, "base:1") end)
refused("group follow", function() return C.issueGroup("Alpha", "follow", nil, player) end, true)
refused("group addon", group(addon.id), true)
refused("board group", group("board_vehicle"), true)
a.car, b.car = vehicle, vehicle
refused("exit group", group("exit_vehicle"), true)
a.car, b.car = nil, nil

local control = SC.CompanionControl
local finished = 0
local function onFinished() finished = finished + 1 end
local ok, why = control.order(b.id, "follow")
check(not ok and why == "order_refused", "public order " .. tostring(why))
local handle, reason = control.moveTo("qa", b.id, target, onFinished)
check(not handle and reason == "move_refused" and control.activeCount() == 0 and finished == 0,
    "public move " .. tostring(reason))
check(C.issue(b.id, "set_scavenge", false, player) and not C.peek(b).scavenge, "stationary setting")
heal()
hook = function()
    if not R.blocksMovement(b) then check(R.mark(b, "right"), "new injury during preparation") end
end
refused("single callback", single(addon.id), false, 1)
heal()
refused("group callback", group(addon.id), true, 1)
hook = nil
heal()
check(group("follow")() and C.peek(a).order == "follow" and C.peek(b).order == "follow", "recovered group")
check(control.order(b.id, "regroup"), "recovered public order")
handle, reason = control.moveTo("qa", b.id, target, onFinished)
check(type(handle) == "string" and control.activeCount() == 1, "recovered public move " .. tostring(reason))
check(control.stopMove("qa", handle) and finished == 1, "finish exactly once")
check(single(addon.id)() and calls == 3, "recovered addon")
check(C.issue(b.id, "follow", nil, player), "leave add-on order")

local function run(actor, action)
    return SC.Actor.setMovement(actor, "run", { action = action, urgent = true, dx = 1, dy = 0 })
end
local function movement(who, name, attempt)
    local before = moves
    local accepted, failure = attempt(who)
    check(accepted == false and failure == "cannot_walk" and before == moves, name .. " refused " .. tostring(failure))
end

-- A legitimate urgent move already waiting on a commit must recheck on dispatch.
local token = S.begin(b, { owner = "medical", action = "apply_treatment", targetKey = "patient:1",
    priority = S.Priority.NEEDS, interruptible = true })
check(token and S.transition(token, "committing"), "medical commit")
ok, why = run(b, "combat_retreat")
check(not ok and S.urgentStatus(b).state == "queued", "urgent queued before injury " .. tostring(why))
local before = moves
check(not R.mark(b, "right") and not R.blocksMovement(b) and S.urgentStatus(b).state == "queued",
    "leave active owner and pending urgent request intact")
-- A separately restored marker must still veto dispatch after a previous owner commits.
SC.Registry.byId(b.id).rescueLeg = "right"
check(S.commit(token, { mutation = "treatment" }) and S.transition(token, "verifying")
    and S.complete(token, "verified"), "existing action completes")
local urgent = S.urgentStatus(b)
check(urgent.state == "failed" and urgent.reason == "cannot_walk" and before == moves,
    "queued movement denied " .. tostring(urgent.reason))
movement(b, "supervisor", function(v)
    return SC.Locomotion.authorize(v, "run", { action = "combat_retreat", emergency = true })
end)
for _, action in ipairs({ "follow", "ordered_move", "escape", "combat_retreat", "backstep",
        "move_to_treat", "climb_window", "climb_ladder", "board_vehicle", "exit_vehicle",
        "recover_from_downed", "unlisted_action" }) do
    movement(b, action, function(v) return run(v, action) end)
end
local locomotion = SC.Locomotion
SC.Locomotion = nil
movement(b, "missing locomotion", function(v) return run(v, "follow") end)
SC.Locomotion = locomotion
for _, action in ipairs({ "downed", "apply_splint", "kneel_treat", "replace_bandage",
        "rip_clothing_for_bandage", "eat_food", "drink_item" }) do
    check(locomotion.authorize(b, "walk", { action = action }), "stationary " .. action)
end
ok, why = SC.Actor.setMovement(b, "walk", { action = "downed" })
check(ok and downed == 1 and moves == before, "native downed " .. tostring(why))
local reads = geometryReads
movement(b, "route", function(v) return N.request(v, target, "walk", { action = "follow" }) end)
movement(b, "nearest", function(v) return N.requestAny(v, { target }, "walk", { action = "work" }) end)
check(reads == geometryReads, "no path search on a refused destination")
movement(b, "crowd", function(v) return N.serviceCrowdYield(v, {}) end)
movement(b, "fire", function(v) return N.campFireStep(v, v:getSquare(), square(13, 10, 0)) end)
check(reads == geometryReads, "no crowd or fire route inspection")
b.leg.time = nil
check(R.mobility(b) == "down" and R.blocksMovement(b), "unreadable injury remains protected")
b.leg.time, b.leg.splint = 30, true
check(R.mobility(b) == "down", "a splint without support does not permit a limp")
b.leg.factor = 0.7
check(R.mobility(b) == "assisted" and R.blocksMovement(b), "needs assistance")
refused("assisted order", single("follow"))
refused("assisted group", group("follow"), true)
movement(b, "assisted walking alone", function(v) return run(v, "follow") end)
b.leg.splint = false
check(R.mobility(b) == "down" and R.blocksMovement(b), "lost splint")
b.leg.time = 0
check(R.mobility(b) == "independent" and not R.blocksMovement(b), "healed after treatment")
ok, why = run(b, "follow")
check(ok and moves == before + 1, "native movement restored " .. tostring(why))

-- An actual unsettled job makes a new follow order wait for its camp owner.
-- Removing the job once the companion heals must not revive the old request.
local created, base = SC.BaseLife.create(player:getSquare(), "Test camp")
check(created, "created camp")
local worker = actor(9, "sc-rescue-worker")
check(C.issue(worker.id, "base_duty", nil, player), "entered base duty")
base.jobs[1] = { id = "job:1", type = "replace_bandage", state = "active", assignedId = worker.id,
    target = { patientId = a.id, medicalVisit = { owner = worker.id, phase = "treating" } } }
local cause
ok, why, cause = C.issue(worker.id, "follow", nil, player)
check(ok and why == "base_order_pending" and C.pendingBaseOrder(worker)
        and cause == "base_work_cancel_unavailable", "queued base departure " .. tostring(why) .. " " .. tostring(cause))
check(not R.mark(worker, "right") and not R.blocksMovement(worker)
    and C.pendingBaseOrder(worker) and C.peek(worker).order == "base_duty", "busy duty retains order")
-- Exercise the retry guard even for legacy duty restored with a blocked patient.
SC.Registry.byId(worker.id).rescueLeg = "right"
local now = SC.GameplayUtil.nowMs()
ok, why = C.updatePendingOrder(worker, player, now + 1)
check(not ok and why == "cannot_walk" and not C.pendingBaseOrder(worker), "drop delayed order")
base.jobs[1] = nil
worker.leg.time = 0
check(R.mobility(worker) == "independent" and not C.updatePendingOrder(worker, player, now + 1000)
    and C.peek(worker).order == "base_duty", "healed with no delayed follow")
check(C.issue(worker.id, "follow", nil, player) and C.peek(worker).order == "follow", "fresh order after recovery")

-- Travel, in contrast to an occupied job, can be interrupted safely.
-- Exercise a real move with a pending handle and a native movement request.
local traveller = actor(16, "sc-rescue-traveller")
local ownSquare = traveller.getCurrentSquare
traveller.getCurrentSquare = function() return square(8, 10, 0) end
check(not R.mark(traveller, "right") and not R.blocksMovement(traveller), "wrong native square")
traveller.getCurrentSquare = ownSquare
local oldDamage = traveller.getBodyDamage
traveller.getBodyDamage = function() error("unreadable") end
check(not R.mark(traveller, "right") and not R.blocksMovement(traveller), "unreadable fracture")
traveller.getBodyDamage = oldDamage
local guard = SC.Registry.blocksMovement
SC.Registry.blocksMovement = nil
local allowed = SC.Locomotion.authorize(traveller, "walk", { action = "follow" })
local board, blocked = SC.Vehicle.preflightBoard(traveller, nil, 1, false)
SC.Registry.blocksMovement = guard
check(allowed and not board and blocked == "vehicle is required", "ordinary partial service")
local supervisor = S.begin(traveller, { owner = "medical", action = "apply_treatment",
    targetKey = "patient:2", priority = S.Priority.NEEDS, interruptible = true })
check(supervisor and not R.mark(traveller, "right") and not SC.Registry.blocksMovement(traveller)
    and S.peekOwner(traveller) == "medical", "active owner kept")
check(S.cancel(traveller, "test_finished"), "real owner released")
local stay = C.beginTemporaryStay(traveller, "medical")
check(stay and not R.mark(traveller, "right") and C.isTemporaryStay(traveller)
    and not R.blocksMovement(traveller), "temporary owner still active")
check(C.endTemporaryStay(traveller, stay), "temporary owner released")
local completed, callback = 0, nil
handle, reason = control.moveTo("qa", traveller.id, target, function(row)
    completed = completed + 1
    callback = { handle = row.handle, outcome = row.outcome, reason = row.reason,
        blocked = R.blocksMovement(traveller), order = C.peek(traveller).order,
        stopped = not traveller:isMoving() and not traveller:hasPendingMovement(),
        attempt = C.issue(traveller.id, "follow", nil, player) }
end)
check(handle and control.moveStatus("qa", handle) == "pending" and C.peek(traveller).order == "move_to",
    "running move " .. tostring(reason))
check(N.peek(traveller) and traveller:isMoving() and traveller:hasPendingMovement(), "native request in flight")
local serial = C.peek(traveller).commandSerial
traveller.stopDenied = true
check(not R.mark(traveller, "right") and not R.blocksMovement(traveller)
    and C.peek(traveller).commandSerial == serial and C.peek(traveller).order == "move_to"
    and traveller:isMoving() and completed == 0, "unconfirmed stop leaves move owned")
traveller.stopDenied = false
check(R.mark(traveller, "right") and R.mobility(traveller) == "down", "interrupt live travel")
local post = C.peek(traveller)
check(post.order == "stay" and post.anchor.x == traveller:getX() and post.commandSerial == serial + 1
    and post.anchor.square == traveller:getCurrentSquare() and not N.peek(traveller)
    and post.tacticalTarget == nil and traveller.data.SC_Order == "stay"
    and not traveller:isMoving() and not traveller:hasPendingMovement(), "old destination retired")
check(completed == 1 and callback.handle == handle and callback.outcome == "interrupted"
    and callback.reason == "order_changed" and callback.blocked and callback.order == "stay"
    and callback.stopped and not callback.attempt, "one protected callback after posting")
check(control.moveStatus("qa", handle) == "interrupted" and control.activeCount() == 0,
    "no outstanding move")
local lookalike = actor(15)
lookalike.data.SC_Id = traveller.id
check(SC.Registry.blocksMovement(traveller) and not SC.Registry.blocksMovement(lookalike)
    and not R.blocksMovement(lookalike), "only the registered object is held")
local service = SC.Rescue
SC.Rescue = nil
movement(traveller, "core navigation", function(v) return N.request(v, target, "walk", { action = "follow" }) end)
movement(traveller, "core movement", function(v) return run(v, "follow") end)
local corePrepared, coreDenial = SC.Vehicle.preflightBoard(traveller, vehicle, 1, false)
SC.Rescue = service
check(not corePrepared and coreDenial == "cannot_walk", "board guard independent of feature load order")
local wording = SC.ActionFeedback.reason("cannot_walk")
check(wording.known and wording.kind == "cannot_walk" and wording.cause and wording.nextStep, "injury feedback")
local prepared, denial = SC.Vehicle.preflightBoard(traveller, vehicle, 1, false)
check(not prepared and denial == "cannot_walk", "direct boarding preflight " .. tostring(denial))
SCSplitScreenProbe = { isLeader = function() return false end }
ok, why = SC.Expedition.start({ SC.Registry.byId(a.id), SC.Registry.byId(traveller.id) })
check(not ok and why == "cannot_walk" and not SC.Expedition.isMember(a)
    and not SC.Expedition.isMember(traveller), "mixed trip refused " .. tostring(why))
ok, why = SC.Expedition.start({ SC.Registry.byId(a.id) })
check(not ok and why == "local_view_restore_bridge_unavailable", "ordinary crew reaches native view " .. tostring(why))
traveller.at = 18
check(R.post(traveller) and C.peek(traveller).anchor.x == 18.5
    and traveller.data.SC_AnchorX == 18.5 and SC.Registry.byId(traveller.id).state.order.current == "stay" and completed == 1, "post on release")
before = moves
traveller.leg.time = 0
check(R.mobility(traveller) == "independent" and not R.post(traveller), "healthy cannot repost")
control.pulse()
check(completed == 1 and moves == before and C.peek(traveller).order == "stay"
    and C.peek(traveller).anchor.x == 18.5, "no replay on recovery")
check(control.order(traveller.id, "follow") and C.peek(traveller).order == "follow",
    "fresh order after travel interruption")

-- Use the stock garage story guard. Membership becomes provisional between
-- detach and acceptance, while the injury post belongs to the actor throughout.
do
    local id = "sc-rescue-eli"
    local story, faction = "garage_rescue_eli_rourke", "faction-rescue"
    local home = { id = faction, archetype = "oddball_resident", lifecycle = "settled",
        members = { { key = "member-1", role = "leader", alive = true, actorId = id } },
        oddball = { id = story, spawned = true, injurySeeded = true, doorOpened = true,
            treatmentOpenedByPlayer = true, splintReceived = true, bandageReceived = true,
            rescued = true, stage = "treated", site = {} } }
    SC.Factions = {
        group = function(key) if key == faction then return home end end,
        affiliation = function(entry)
            if entry and entry.id == id then return { group = home, member = home.members[1] } end
        end,
    }
    assert(SC.Oddballs.restore({ version = 1, seeded = { [story] = { groupId = faction, day = 1 } }, retired = {} }))
    local patient = actor(21)
    patient.__class, patient.id = "IsoSurvivor", id
    patient:getCurrentSquare().HasStairs = function() return false end
    local entry = assert(SC.Registry.register(patient, { id = id, recruited = false,
        factionId = faction, factionRole = "leader", factionLeader = true,
        state = { order = { current = "faction_duty", commandSerial = 1, workMode = "build" } } }))
    entry.rescueLeg = "left"
    local member = home.members[1]
    member.actorId = "sc-garage-visitor"
    check(not C.postPatient(patient, entry), "another garage occupant cannot take the post")
    member.actorId = id
    home.oddball.id = "window_spiffo_kevin"
    check(not C.postPatient(patient, entry), "a different story cannot take the post")
    home.oddball.id, home.oddball.rescued = story, false
    check(not C.postPatient(patient, entry), "untreated resident refused")
    home.oddball.rescued = true
    local dutyMode = C.peek(patient).workMode
    check(C.postPatient(patient, entry) and not entry.recruited and entry.factionId == faction
        and entry.factionLeader and entry.state.order.current == "faction_duty"
        and patient.data.SC_AnchorX == 21.5 and C.peek(patient).workMode == dutyMode, "resident duty retained")
    patient.at = 22
    patient:getCurrentSquare().HasStairs = function() return false end
    check(C.postPatient(patient, entry) and patient.data.SC_AnchorX == 22.5
        and C.peek(patient).anchor.square == patient:getCurrentSquare(), "reposted on the new landing")
    local origin = { actorId = id, factionId = faction, factionRole = "leader",
        memberKey = member.key, folk = story }
    function patient:hasCompanionRescuePost() return self.pendingPost == true end
    local rest = SC.Actor.injuryAtRest
    SC.Actor.injuryAtRest = function(who) return who == patient end
    local lease = assert(S.begin(patient, { owner = "rescue", action = "carry",
        priority = S.Priority.PLAYER, targetKey = "patient:eli" }))
    check(not C.postPatient(patient, entry) and not C.patientAtRest(patient, entry)
        and S.isCurrent(lease), "cannot replace a live grip")
    assert(S.complete(lease, "lowered"))
    member.away = "recruitment_trial"
    home.recruitment = { candidateKey = member.key, actorId = id, status = "candidate" }
    patient.pendingPost = true
    check(not C.beginFactionTrial(patient, origin, player) and not entry.recruited, "pending post refuses trial")
    patient.pendingPost = false
    patient.at = 21
    check(not C.beginFactionTrial(patient, origin, player) and not entry.recruited, "displaced patient refuses trial")
    patient.at = 22
    local function settled(recruit)
        return entry.recruited == recruit and entry.rescueLeg == "left" and C.patientAtRest(patient, entry)
            and C.peek(patient).anchor.x == 22.5 and patient.data.SC_AnchorX == 22.5
            and entry.state.order.current == (recruit and "stay" or "faction_duty")
            and (recruit and entry.factionId == nil and entry.state.folk == story
                or not recruit and entry.factionId == faction and entry.state.folk == nil)
    end
    origin.actorId = "sc-garage-visitor"
    check(not C.beginFactionTrial(patient, origin, player) and settled(false), "foreign trial refused")
    origin.actorId = id
    local relation, diary, sound = SC.Relationship, SC.Diary, SC.GameplayUtil.playUISound
    local starts, joins, pages, alerts = 0, 0, 0, 0
    SC.Relationship = { noteEvent = function(_, kind)
        if kind == "faction_trial_started" then starts = starts + 1 end
        if kind == "faction_recruited" then joins = joins + 1 end
    end }
    SC.Diary = { noteRecruited = function() pages = pages + 1 end }
    SC.GameplayUtil.playUISound = function() alerts = alerts + 1 end
    check(C.beginFactionTrial(patient, origin, player) and settled(true) and starts == 1, "trial keeps resting post")
    home.recruitment.status = "trial"
    check(C.returnFactionTrial(patient, origin) and settled(false), "return keeps post and original duty")
    check(C.beginFactionTrial(patient, origin, player, true) and settled(true) and starts == 1,
        "trial repair keeps post without another reward")
    local old, _, stale = C.completeFactionTrial(patient, origin, player)
    check(old and settled(true) and not stale() and joins + pages + alerts == 0, "no early join effects")
    local joined, reason, commit = C.completeFactionTrial(patient, origin, player)
    check(joined and settled(true) and reason == "joined_permanently" and joins + pages + alerts == 0,
        "permanent recruitment keeps post pending ledger")
    member.away, member.actorId, member.departedActorId, member.departed = nil, nil, id, true
    home.lifecycle, home.recruitment.status, home.recruitment.joinedActorId = "destroyed", "joined", id
    SC.Factions.member = function(which, key) if which == home and key == member.key then return member end end
    SC.Oddballs.retire(home, "recruited")
    check(not stale() and commit() and not commit() and joins == 1 and pages == 1 and alerts == 1,
        "only the committed trial earns the join effects once")
    SC.Relationship, SC.Diary, SC.GameplayUtil.playUISound = relation, diary, sound
    SC.Actor.injuryAtRest = rest
end

SC_TEST_REPORT = "RESCUE_MOVEMENT_PASS checks=" .. checks
