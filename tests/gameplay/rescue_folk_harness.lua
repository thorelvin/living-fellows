-- SPDX-License-Identifier: MIT
-- A resting garage survivor can volunteer for a trial. The ledger and
-- Commands must agree on every transfer, even on a refused completion.
local SC = LivingFellows
local F, O, H, C = SC.Factions, SC.Oddballs, SC.FolkRescue, SC.Commands
local Trial, Rescue = SC.FactionRecruitment, SC.Rescue
local story, faction, id = "garage_rescue_eli_rourke", "faction-rescue", "sc-rescue-eli"
local checks, steps = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then error("rescue folk " .. checks .. " " .. tostring(message)) end
end

local function step()
    steps = steps + 1
    return false
end
assert(SC.Actor._setProviderForTests({
    testOnly = true,
    isActor = function(_, actor) return actor.__class == "IsoSurvivor" end,
    validate = function() return true end,
    move = step, path = step, stop = function() return true end,
}))
local point = { x = 10, y = 10, z = 0 }
local garage = {
    id = faction, name = "Garage", archetype = "oddball_resident", lifecycle = "settled",
    standing = "Trusted", reputation = 40, discovered = true, jobs = {}, history = {}, offenses = {},
    house = { id = "8:8:14:14", bounds = { x1 = 8, y1 = 8, x2 = 14, y2 = 14, z = 0 },
        anchor = point, interior = { point }, openings = {} },
    members = { { key = "member-1", role = "leader", alive = true, actorId = id, hibernated = false,
        identity = { forename = "Eli", surname = "Rourke", gender = "male" } } },
    oddball = { id = story, stage = "treated", spawned = true, doorOpened = true,
        injurySeeded = true, treatmentOpenedByPlayer = true, rescued = true, splintReceived = true,
        bandageReceived = true, recruitment = true,
        site = { kind = "resident", spawn = point, anchor = point,
            rescueDoor = { kind = "door", x = 11, y = 10, z = 0, objectIndex = 0 } } },
}
assert(O.restore({version = 1, seeded = { [story] = { day = 1, groupId = faction } }, retired = {}}))
local loaded, failure = F.restore({ schema = 1, sequence = 1, order = { faction }, groups = { [faction] = garage } })
check(loaded, failure)
local group = F.group(faction)
local member = group.members[1]
local patient = { __class = "IsoSurvivor", data = {}, id = id, seated = true }
local player = { __class = "IsoPlayer", data = {} }
local floor = { x = 22, y = 10, z = 0 }
function floor:getX() return self.x end
function floor:getY() return self.y end
function floor:getZ() return self.z end
function floor:TreatAsSolidFloor() return true end
function floor:HasStairs() return false end
function floor:haveFire() return false end
function floor:getBrokenGlass() return self.glass end
function floor:getVehicleContainer() return nil end
function floor:isVehicleIntersecting() return false end
function floor:getMovingObjects() return { size = function() return 0 end } end
function floor:isCanSee() return self.visible == true end
function patient:emitCompanionSpeech() return true end
function patient:getModData() return self.data end
function patient:getX() return floor.x + 0.5 end
function patient:getY() return floor.y + 0.5 end
function patient:getZ() return floor.z end
function patient:getSquare() return floor end
function patient:getCurrentSquare() return floor end
function patient:hasCompanionRescuePost() return false end
function patient:getVehicle() return nil end
function patient:isMoving() return false end
function patient:hasPendingMovement() return false end
function patient:isDead() return false end
BodyPartType = { LowerLeg_L = "left", LowerLeg_R = "right" }
local leg = { getFractureTime = function() return 42 end, isSplint = function() return true end,
    getSplintFactor = function() return 0.8 end }
local body = { getBodyPart = function(_, part) if part == BodyPartType.LowerLeg_L then return leg end end }
function patient:getBodyDamage() return body end
function player:getPlayerNum() return 0 end
function player:getX() return patient:getX() - 1 end
function player:getY() return patient:getY() end
function player:getZ() return patient:getZ() end
function player:getModData() return self.data end
function player:isDead() return false end
function getSpecificPlayer(index) if index == 0 then return player end end
local function register()
    return assert(SC.Registry.register(patient, { id = id, recruited = false,
        factionId = faction, factionRole = "leader", factionLeader = true,
        state = { order = { current = "faction_duty", commandSerial = 1, workMode = "build" } } }))
end
local entry = register()
local U = SC.GameplayUtil
U.canSee = function() return true end
SC.Actor.injuryAtRest = function(actor) return actor == patient and actor.seated end
entry.rescueLeg = "left"
check(C.postPatient(patient, entry) and C.patientAtRest(patient, entry), "post a resting resident")
local function settled(recruited)
    local command = C.peekExisting(patient)
    return entry.recruited == recruited and entry.rescueLeg == "left" and C.patientAtRest(patient, entry)
        and command.anchor.x == patient:getX() and patient.data.SC_AnchorX == patient:getX()
        and command.order == (recruited and "stay" or "faction_duty")
        and command.order == entry.state.order.current
        and (recruited and entry.factionId == nil and entry.state.folk == story
            or not recruited and entry.factionId == faction and entry.state.folk == nil)
end
check(settled(false) and H.patient(entry, patient) and not H.trial(entry), "resident post")
check(H.willing(entry, patient, player) and Rescue.mobility(patient) == "assisted", "treated volunteer")
group.standing = "Hostile"
check(not H.willing(entry, patient, player) and H.patient(entry, patient) and settled(false),
    "changing trust stops offers without erasing the injury post")
group.standing = "Trusted"
SC.AddonScenes = { hasPerson = function(which) return which == id end }
check(not H.willing(entry, patient, player), "a scene prevents fresh consent")
SC.AddonScenes = nil
-- One displaced patient. The store and spawn provider stand in for native
-- bodies. Both sides use the real registry and the real faction wake queue.
do
    local oldActor, oldEntry = patient, entry
    local snapshot = {
        id = id, recruited = false, factionId = faction, factionRole = "leader",
        factionLeader = true, rescueLeg = "left", order = { current = "faction_duty",
            anchor = { x = patient:getX(), y = patient:getY(), z = patient:getZ() } },
        position = { x = patient:getX(), y = patient:getY(), z = patient:getZ() },
    }
    local storage, remove, hostile = SC.Persistence, SC.Actor.remove, F.hostileTargetFor
    local beginSpawn, pollSpawn = SC.Actor.beginSpawn, SC.Actor.pollSpawn
    local grid, clear, sight, spawned = U.gridSquare, U.isClearActorSpawnSquare, U.canSee, O.spawned
    local hidden, blocked, ticket, starts, finishes = true, false, nil, 0, 0
    SC.Persistence = {
        captureRecord = function(record, vehicle, options)
            if record == entry and not vehicle and options.preserveNativeIds then return snapshot end
        end,
        finishRestoredActor = function(actor, saved)
            check(actor == patient and saved.id == id and saved.rescueLeg == "left", "wake patient")
            finishes = finishes + 1
        end,
    }
    U.gridSquare = function(x,y,z)
        if x == floor.x and y == floor.y and z == floor.z then return floor end
    end
    U.isClearActorSpawnSquare = function(q) return q == floor and not blocked end
    U.canSee = function() return not hidden end
    F.hostileTargetFor = function() return nil end
    SC.Actor.remove = function(actor) return SC.Registry.unregister(actor) == entry end
    SC.Actor.beginSpawn = function(q, profile)
        check(q == floor and profile.id == id and profile.state == member.snapshot, "exact wake ticket")
        starts = starts + 1
        ticket = {}
        return ticket
    end
    SC.Actor.pollSpawn = function(token)
        assert(token == ticket)
        patient = U.copyShallow(oldActor)
        patient.data = {}
        entry = register()
        entry.rescueLeg = member.snapshot.rescueLeg
        return patient
    end
    O.spawned = function(g, actor)
        return g == group and actor == patient and H.patient(entry, actor)
    end
    check(F._hibernateMemberForTests(group, member, player) and F.retainsActor(id)
        and not SC.Registry.byId(id) and H.wake(group, member.snapshot), "sleep keeps the displaced post")
    local durable = assert(F.export())
    local wake = durable.groups[faction].oddball.site.wake
    wake.x = 10
    check(not F.restore(durable) and F.group(faction) == group, "reject the former garage as post")
    wake.x = floor.x
    check(F.restore(durable), "accept the recorded wake after a group roundtrip")
    group = F.group(faction)
    member = group.members[1]
    blocked = true
    check(not F._chooseMemberSquareForTests(group, 1), "wait for the exact landing")
    blocked = false
    floor.glass = {}
    check(not F._chooseMemberSquareForTests(group, 1), "glass on the displaced post prevents wake selection")
    floor.glass = nil
    local q = F._chooseMemberSquareForTests(group, 1)
    check(q == floor, "use the displaced floor")
    local function pulse(t)
        local left = 5
        F.pulse(player, t, function() left = left - 1 return left end)
    end
    for t = 1, 12 do
        pulse(t * 1000)
        if member.waking then break end
    end
    check(member.waking and starts == 0, "wake only queued")
    floor.visible = true
    check(not F._beginNextSpawnForTests(player) and not member.waking and starts == 0,
        "reject visibility after queuing")
    floor.visible = false
    for t = 13, 24 do
        pulse(t * 1000)
        if member.waking then break end
    end
    check(member.waking and starts == 0, "same patient queued again")
    floor.glass = {}
    check(not F._beginNextSpawnForTests(player) and not member.waking and starts == 0 and member.snapshot
        and member.hibernated and not member.spawnFailure, "glass after queueing keeps the same sleeping patient")
    floor.glass = nil
    for t = 25, 44 do
        pulse(t * 1000)
        if finishes == 1 then break end
    end
    check(starts == 1 and finishes == 1 and not F.retainsActor(id)
        and not member.hibernated and not member.snapshot and not group.oddball.site.wake
        and not member.spawnFailure and H.patient(entry, patient) and not H.patient(oldEntry, oldActor),
        "one wake with the same identity and a fresh actor")
    check(C.postPatient(patient, entry) and settled(false), "post after wake")
    SC.Persistence, SC.Actor.remove, F.hostileTargetFor = storage, remove, hostile
    SC.Actor.beginSpawn, SC.Actor.pollSpawn = beginSpawn, pollSpawn
    U.gridSquare, U.isClearActorSpawnSquare, U.canSee, O.spawned = grid, clear, sight, spawned
end
local starts, joins, pages, alerts = 0, 0, 0, 0
SC.Relationship = { noteEvent = function(_, event)
    if event == "faction_trial_started" then starts = starts + 1 end
    if event == "faction_recruited" then
        check(H.joined(entry, patient) and not H.trial(entry), "record choice before rewards")
        joins = joins + 1
    end
end }
SC.Diary = { noteRecruited = function() pages = pages + 1 end }
U.playUISound = function() alerts = alerts + 1 end
local function ask(forced)
    local accepted, reason = Trial.ask(faction, player, forced)
    check(accepted, reason)
end
local function begin(forced, refusal)
    local old, output = SC.Downtime, print
    local calls, warning = 0, nil
    SC.Downtime = { cancel = function(actor, reason)
        if actor == patient and reason == "faction_transition" then calls = calls + 1 end
        return false, refusal
    end }
    print = function(message)
        if string.find(tostring(message), "commands faction-transition-downtime", 1, true) then
            warning = message
        else output(message) end
    end
    local accepted, reason = Trial.startTrial(faction, player, forced)
    SC.Downtime, print = old, output
    check(accepted, reason)
    check(calls == 1, "downtime cancellation uses the transferring patient")
    if refusal then
        check(warning and string.find(warning, refusal, 1, true), "report a refused downtime cancellation")
    else
        check(not warning, "no cleanup warning for absent downtime")
    end
    check(H.trial(entry) and not H.joined(entry, patient) and settled(true) and not H.patient(entry, patient),
        "trial holds the same point")
end
ask(false)
local records = #group.history
local lease = assert(SC.ActionSupervisor.begin(patient, { owner = "rescue", action = "carry",
    priority = SC.ActionSupervisor.Priority.PLAYER, targetKey = "patient:eli" }))
check(not Trial.startTrial(faction, player, false) and not member.away and starts == 0
    and #group.history == records and SC.ActionSupervisor.isCurrent(lease), "a live grip cannot detach")
assert(SC.ActionSupervisor.complete(lease, "lowered"))
begin(false)
local restore = F.restoreMemberFromRecruitment
F.restoreMemberFromRecruitment = function() return false, "refused" end
check(not Trial.returnNow(faction, player, false) and settled(true) and H.trial(entry)
    and starts == 1, "failed return preserves the trial without a second reward")
F.restoreMemberFromRecruitment = restore
check(Trial.returnNow(faction, player, false) and H.patient(entry, patient) and settled(false)
    and not H.trial(entry), "return to duty on the same tile")
-- Skip only the cooldown so the second voluntary trial can be checked here.
group.recruitment.cooldownUntilHour = 0
ask(false)
begin(false, "downtime_cancel_rejected")
local complete = F.completeMemberRecruitment
F.completeMemberRecruitment = function() return false, "refused" end
check(not Trial.decide(faction, player, "join", true) and settled(true) and H.trial(entry)
    and joins + alerts + pages == 0, "no failed join bonus or change of ownership")
F.completeMemberRecruitment = complete
local joined, detail = Trial.decide(faction, player, "join", true)
check(joined, detail)
check(H.joined(entry, patient) and not H.trial(entry) and not H.patient(entry, patient) and settled(true),
    "permanent recruit retains the same post")
check(steps == 0 and starts == 2 and joins == 1 and alerts == 1 and pages == 1, "exactly one reward")
check(not Trial.decide(faction, player, "join", true) and joins == 1, "cannot rejoin")
local world, events = assert(F.export()), assert(O.export())
check(O.restore(events) and F.restore(world) and H.joined(entry, patient) and settled(true),
    "accepted recruit survives story and group roundtrip")
local lastActor, lastEntry = patient, entry
local proof = entry.state
assert(SC.Registry.unregister(patient))
patient = U.copyShallow(lastActor)
patient.data = {}
entry = assert(SC.Registry.register(patient, { id = id, state = proof, recruited = true }))
entry.rescueLeg = "left"
check(C.postPatient(patient, entry) and settled(true) and H.joined(entry, patient)
    and not H.joined(lastEntry, lastActor) and not H.trial(entry), "fresh actor keeps permanent attribution")
check(starts == 2 and joins == 1 and alerts == 1 and pages == 1 and steps == 0,
    "restoring the permanent recruit cannot replay recruitment")
SC_TEST_REPORT = "RESCUE_FOLK_PASS checks=" .. checks
