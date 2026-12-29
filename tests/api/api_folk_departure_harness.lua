-- SPDX-License-Identifier: MIT
-- Real Folk registration, faction and encounter documents, public writes,
-- scene and dialogue admission and retirement. Native actor adapters stand
-- in for the game's spawn, sight, movement, persistence and removal queue.
local SC = LivingFellows
local U, F, O = SC.GameplayUtil, SC.Factions, SC.Oddballs
local passed = 0
local function check(ok, message)
    assert(ok, message)
    passed = passed + 1
end

local player, second = { x = 101, y = 100, z = 0 }, { x = 102, y = 100, z = 0 }
local point = { x = 100, y = 100, z = 0 }
local visible, records, pending, busy, events = {}, {}, {}, {}, {}
local allowRemoval, removed, attempts, walked = false, 0, 0, 0
function getGameTime()
    return { getWorldAgeHours = function() return 80 end, getTimeOfDay = function() return 8 end }
end
function getNumActivePlayers() return 2 end
local secondSlot = 1
function getSpecificPlayer(index) return index == 0 and player or index == secondSlot and second or nil end
function getPlayer() return player end
U.gridSquare = function(x, y, z)
    if x == point.x and y == point.y and z == point.z then return point end
end
U.isClearActorSpawnSquare = function(square) return square == point end
U.canSee = function(viewer, actor) return visible[viewer] == actor end
U.isValidActor = function(actor) return actor ~= nil and not actor.dead end
U.isSleeping = function() return false end
U.sameFloor = function(a, b) return a.z == b.z end
U.distance = function(a, b) return math.abs(a.x - b.x) + math.abs(a.y - b.y) end
U.playMs = function() return SC_TEST_CLOCK end
U.isDead = function(actor) return actor.dead == true end
U.squareOf = function(actor) return actor and point end
U.position = function(actor) return actor.x, actor.y, actor.z end
U.config = SC.Config.get
SC.Registry, SC.Persistence, SC.Actor = {}, {}, {}
SC.Registry.byId = function(id) return records[id] end
SC.Registry.idOf = function(actor) return actor.id end
SC.Registry.isValidId = function(id) return type(id) == "string" and id:sub(1, 3) == "sc-" end
SC.Registry.isActive = function(actor, id)
    return records[id] and records[id].actor == actor and not actor.inactive
end
SC.Persistence.isPending = function(id) return pending[id] ~= nil end
SC.Persistence.pendingRestoreStatus = function(id) return pending[id] and pending[id].status end
SC.Persistence.pendingFactionPosition = function(id, groupId)
    local saved = pending[id]
    if saved and saved.factionId == groupId then return point.x, point.y, point.z end
end
SC.Persistence.retirePendingFactionActor = function(id, groupId)
    if records[id] or pending[id] and pending[id].factionId ~= groupId then return false end
    pending[id] = nil
    return true
end
SC.Actor.remove = function(actor)
    attempts = attempts + 1
    if not allowRemoval then return false, "pending" end
    check(records[actor.id].actor == actor, "only the current actor is removed")
    records[actor.id], removed = nil, removed + 1
    return true
end
SC.BanditCaptivity = { walkAway = function(actor, from, reason)
    if records[actor.id] and from == player and reason == "person_leave" then walked = walked + 1 end
    return true
end }
SC.FolkMoves = { style = function() return {} end }
SC.Vehicle = { contains = function(id) return busy.vehicle == id end }
SC.Expedition = { isMemberId = function(id) return busy.expedition == id end }
SC.HomeTrip = { isMemberId = function(id) return busy.home == id end }
SC.CompanionControl = { movingPerson = function(id) return busy.move == id end, onErrand = function() return false end }
SC.Trade = {
    hasPendingFaction = function(id) return busy.faction == id end,
    hasPendingActor = function(id) return busy.trade == id end,
}
SC.AddonPlayer = { livePlayer = function() return player end }
SC.Positioning = {
    activeConversation = function(actor)
        if actor and busy.talk == actor.id then return { partner = player } end
    end,
    holdConversation = function() return true end, beginConversation = function() return true end,
}
SC.Allegiance = { isHostile = function() return false end }
SC.Lifecycle.on("person.left", "folk-test", function(payload) events[#events + 1] = payload end)

local owner = "test.actor"
local lf = assert(SC.API.addon({ id = owner, name = "Test", version = "1", api = "1.0" }))
local other = assert(SC.API.addon({ id = "test.other", name = "Other", version = "1", api = "1.0" }))
local bind = SC.AddonFolk.binder(function(_, _, _, callback, ...) return pcall(callback, ...) end)
local function denied(ok, why, expected, label)
    check(ok == false and why == expected, label .. " got " .. tostring(ok) .. " " .. tostring(why))
end
local function noLeave(name, why, label, addon)
    local ok, reason = (addon or lf).folk.leave(name)
    denied(ok, reason, why, label)
end
local function noStage(name, stage, why, label, addon)
    local ok, reason = (addon or lf).folk.setStage(name, stage)
    denied(ok, reason, why, label)
end
local unavailable, blocked = "folk_unavailable", "folk_busy"
local callbackCount, startWalk = 0, false
local function recruit(state)
    callbackCount = callbackCount + 1
    noLeave("keeper", blocked, "inside recruitment callback")
    if startWalk then busy.move = state.person end
    return true
end
local function barter()
    noLeave("keeper", blocked, "inside Folk choice")
    return { stage = "agreed", give = { "Base.Nails" } }
end
for _, name in ipairs({ "keeper", "asleep", "restoring", "fallen", "missing" }) do
    local ok, reason = bind({ id = owner }, {
        id = owner .. ":" .. name, firstDay = 0, moves = "post",
        identity = { forename = "Alex", surname = "Baker", female = false },
        where = { rooms = { "garage" } }, kit = {}, lines = {}, canRecruit = recruit,
        menu = { { id = "barter", label = "Barter", choose = barter } },
    })
    check(ok, "bind " .. name .. " " .. tostring(reason))
end
SC.State = { active = false }
assert(SC.ApiHost.seal())
SC.State.active = true
local function place(name)
    local id = "sc-" .. name
    local actor = { id = id, x = point.x, y = point.y, z = point.z }
    local group, why = F.createOddballGroup({
        kind = "resident", room = "garage", spawn = point,
        house = { id = "fixture-" .. name, anchor = point, interior = { point },
            openings = {}, bounds = { x1 = 100, y1 = 100, x2 = 104, y2 = 104, z = 0 } },
    }, assert(O.definition(owner .. ":" .. name)))
    check(group, "place " .. name .. " " .. tostring(why))
    records[id] = { id = id, actor = actor, factionId = group.id, recruited = false, runtime = {} }
    group.members[1].actorId, group.standing = id, "Wary"
    check(O.spawned(group, nil), "spawn " .. name)
    return group.id, id, actor
end
local function reload()
    local factions, stories = assert(F.export()), assert(O.export())
    local ok, reason = F.restore(factions)
    check(ok, "restore factions " .. tostring(reason))
    ok, reason = O.restore(stories)
    check(ok, "restore stories " .. tostring(reason))
end
noStage("keeper", "hello", unavailable, "before appearance")
noLeave("keeper", unavailable, "before appearance")
local gid, id, actor = place("keeper")
reload()
local group, record = F.group(gid), records[id]
local member = group.members[1]
check(group.oddball.addonActorId == id, "first appearance records the unique actor")
check(SC.AddonFolk.movementSubject(owner .. ":keeper", id) == group, "movement checks the same person")
check(not SC.AddonFolk.movementSubject(owner .. ":keeper", "sc-replacement"), "reject a move for a different actor")
check(lf.folk.setStage("keeper", "started"), "set stage after first appearance")
check(lf.folk.get("keeper").stage == "started", "read new stage")

noLeave("keeper", "folk_not_found", "foreign name", other)
noStage("keeper", "stolen", "folk_not_found", "foreign stage", other)
for _, stage in ipairs({ "", "  ", 1, false, {}, string.rep("x", 65), string.rep(string.char(229), 33) }) do
    noStage("keeper", stage, "folk_stage_invalid", "invalid stage")
end
noStage("keeper", nil, "folk_stage_invalid", "nil stage")
check(lf.folk.get("keeper").stage == "started", "invalid writes leave stage intact")
check(lf.folk.setStage("keeper", string.rep("a", 64)), "accept exactly 64 bytes")
check(lf.folk.setStage("keeper", string.rep(string.char(229), 32)), "accept 32 two-byte units")
check(lf.folk.setStage("keeper", "at_home"), "set a distant stage")

local function stale(label)
    noStage("keeper", "stale", unavailable, label .. " stage")
    noLeave("keeper", unavailable, label .. " leave")
    check(group.oddball.stage == "at_home" and not group.oddball.addonLeaving, label .. " unchanged")
end
group.oddball.spawned = false
stale("awaiting appearance")
group.oddball.spawned = true
records[id] = nil
stale("registry hole")
member.actorId = "sc-substitute"
pending[member.actorId] = { factionId = gid }
stale("replacement in the same household")
pending[member.actorId] = nil
member.actorId = id
pending[id] = { factionId = "another" }
stale("other pending owner")
pending[id] = { factionId = gid, status = "spawn_pending" }
stale("pending ticket")
records[id], pending[id] = record, nil
record.factionId = "other"
stale("unrelated owner")
record.factionId, record.recruited = gid, true
stale("already recruited")
record.recruited, actor.id = false, "sc-replacement"
stale("replaced actor")
actor.id, actor.dead = id, true
stale("dead actor")
actor.dead, member.departed = false, true
stale("departed member")
member.departed, member.alive = nil, false
stale("dead member")
member.alive, record.runtime.removalPending = true, true
stale("cleanup pending")
record.runtime.removalPending = nil
local previous = group.recruitment
for _, status in ipairs({ "trial", "joined", "dead" }) do
    group.recruitment = { status = status }
    stale(status)
end
group.recruitment = { status = "candidate" }
noLeave("keeper", blocked, "candidate")
group.recruitment = previous
for _, field in ipairs({ "trade", "faction", "move", "expedition", "home", "vehicle", "talk" }) do
    busy[field] = field == "faction" and gid or id
    noLeave("keeper", blocked, field)
    check(not group.oddball.addonLeaving, "no scheduled departure during " .. field)
    busy[field] = nil
end
busy.move = id
check(lf.folk.setStage("keeper", "on_foot"), "walking permits stage updates")
check(not O.canRecruit(group) and callbackCount == 0, "no recruitment during walk")
busy.move, startWalk = nil, true
check(not O.canRecruit(group) and callbackCount == 1, "recheck a walk after the callback")
busy.move, startWalk = nil, false
check(O.canRecruit(group) and callbackCount == 2, "eligible again when idle")

local D, scenes = SC.AddonDialogue, SC.AddonScenes
local scene = { people = { keeper = id }, beats = { { wait = 1 } } }
check(D.bind(owner, { name = "greet", start = "one",
    nodes = { one = { text = { "Hello" }, choices = {} } } }, {}), "bind dialogue")
check(D.readiness(owner, id, "greet") == nil, "can talk before departure")
local handle, why = scenes.start(owner, scene)
check(handle and scenes.hasPerson(id), "real scene starts " .. tostring(why))
noLeave("keeper", blocked, "active scene")
check(scenes.stop(owner, handle), "scene stops")
visible[player] = actor
SC.FactionRecruitment = { summary = function() return {} end }
SC.Trade.exchangeFolk = function(current, trader)
    check(current == group and trader == actor, "exact trading actor")
    noLeave("keeper", blocked, "inside trade")
    return true
end
check(#O.menuOptions(group, player, actor) == 1, "ordinary Folk menu")
local agreed, reason = O.storyAction(gid, "barter", player)
check(agreed and group.oddball.stage == "agreed", "barter completes " .. tostring(reason))

check(lf.folk.leave("keeper"), "request departure")
noLeave("keeper", blocked, "already leaving")
noStage("keeper", "later", blocked, "stage during departure")
check(group.oddball.addonLeaving == id and lf.folk.get("keeper").state == "active", "saved request is not an exit")
check(not O.canRecruit(group), "pending departure prevents recruitment")
check(#O.menuOptions(group, player, actor) == 0, "no Folk menu while leaving")
check(not O.storyAction(gid, "barter", player), "stale button rejected")
local opened, denial = D.open(owner, id, "greet")
check(not opened and denial == "person_not_found", "no dialogue while leaving")
handle, why = scenes.start(owner, scene)
check(not handle and why == "person_not_found", "no new scene while leaving")
check(D.admits({ id = "sc-ordinary", recruited = true }, "other"), "ordinary companions still admitted")
local intent = O.intentFor(actor, player, {}, group)
check(intent and intent.mode == "folk_leave" and O.update(actor, player, {}, intent, group)
    and walked == 1, "request walks away")

local function lifecycle(current)
    -- Keep the real faction lifecycle but do not roll new random encounters.
    local supply = O.pulse
    O.pulse = function() end
    F._nextProductionAt = 90000
    F.pulse(player, current)
    O.pulse = supply
    SC.PeopleStrangers.pulse()
end
local function pulse(current, remaining)
    local ok, detail, more = O.pulseGroup(group, player, current, remaining)
    SC.PeopleStrangers.pulse()
    return ok, detail, more
end
pulse(1000)
pulse(4000)
check(attempts == 0 and #events == 0 and records[id] == record, "visible actor waits")
visible[player] = nil
local _, _, more = pulse(4200, function() return 0 end)
check(more == true, "empty pulse budget yields")
pulse(6500)
check(attempts == 0, "no unseen credit while over budget")
visible[second] = actor
secondSlot = 3
player.x = 5000
local captures = 0
SC.Persistence.captureRecord = function(current)
    captures = captures + 1
    return { id = current.id, factionId = current.factionId, recruited = false, position = point }
end
lifecycle(8600)
check(captures == 0, "no ordinary hibernation under a second viewer")
check(attempts == 0 and #events == 0, "second viewer still sees the actor")
secondSlot = 1
player.x = 101
visible[second] = nil
pulse(9000)
pulse(10999)
check(attempts == 0 and #events == 0, "sight reset requires a full delay")
local function corrupt(field, value)
    local bad = assert(F.export())
    bad.groups[gid].oddball[field] = value
    check(not F.restore(bad), "reject malformed " .. field)
end
corrupt("addonLeaving", "sc-substitute")
corrupt("addonActorId", "sc-substitute")
reload()
group = F.group(gid)
member = group.members[1]
local state = lf.folk.get("keeper")
check(state.state == "active" and state.stage == "agreed" and state.person == id
    and group.oddball.addonLeaving == id, "restore accepted request and exact stage")
check(not SC.AddonFolk.movementSubject(owner .. ":keeper", id), "no new movement while leaving")
records[id] = nil
-- Exercise the actual recovery path that would normally recreate a resident.
lifecycle(12000)
check(member.actorId == id and not member.spawnQueued, "no replacement for a missing departing actor")
pulse(13000)
pulse(16000)
check(member.actorId == id and not member.departed and #events == 0, "a missing record cannot prove an exit")
records[id] = record
busy.trade = id
pulse(18000)
pulse(22000)
check(attempts == 0 and #events == 0, "late trade still holds departure")
busy.trade = nil
pulse(24000)
check(attempts == 0, "new interval after restore and conflict")
pulse(26000)
check(attempts == 1 and removed == 0 and #events == 0 and not member.departed, "no event on failed removal")
allowRemoval = true
check(pulse(27000), "confirmed removal")
local function left(number, name, person, stage)
    local entry, view = events[number], lf.folk.get(name)
    check(#events == number and entry.id == person and entry.source == owner
        and entry.reason == "addon_leave", "single owned exit for " .. name)
    check(view.state == "left" and view.stage == stage and not view.person, "final readable state for " .. name)
    noLeave(name, unavailable, "terminal leave")
    noStage(name, "late", unavailable, "terminal stage")
end
check(removed == 1 and not records[id] and member.departed and not group.oddball.addonLeaving,
    "exact actor retired once")
left(1, "keeper", id, "agreed")
reload()
group = F.group(gid)
pulse(31000)
check(not F.isActiveGroup(group) and not group.members[1].actorId and removed == 1, "no resurrection")
left(1, "keeper", id, "agreed")

local function offscreen(name, sleeping, number)
    gid, id = place(name)
    records[id] = nil
    group = F.group(gid)
    member = group.members[1]
    if sleeping then
        member.hibernated = true
        group.oddball.site.wake = point
        member.snapshot = { id = id, factionId = gid, recruited = false, position = point }
    else
        pending[id] = { factionId = gid }
    end
    reload()
    group = F.group(gid)
    member = group.members[1]
    if sleeping then
        member.snapshot.factionId = "other"
        noStage(name, "forged", unavailable, "snapshot of another faction")
        member.snapshot.factionId, member.snapshot.recruited = gid, true
        noLeave(name, unavailable, "recruited snapshot")
        member.snapshot.recruited, member.snapshot.position = false, nil
        noLeave(name, unavailable, "unlocated snapshot")
        member.snapshot.position = point
    end
    check(lf.folk.setStage(name, "remote"), "set stage off screen " .. name)
    check(lf.folk.leave(name), "leave off screen " .. name)
    reload()
    group = F.group(gid)
    visible[second] = point
    local countPlayers = getNumActivePlayers
    getNumActivePlayers = nil
    lifecycle(34000)
    check(not group.members[1].waking and not group.members[1].spawnQueued, "no wake while leaving")
    lifecycle(37000)
    getNumActivePlayers = countPlayers
    check(#events == number - 1 and not group.members[1].departed, "saved square in view " .. name)
    visible[second] = nil
    pulse(38000)
    check(pulse(40000), "retire off screen " .. name)
    check(removed == 1 and not group.members[1].snapshot and not pending[id], "retire once " .. name)
    left(number, name, id, "remote")
end
offscreen("asleep", true, 2)
offscreen("restoring", false, 3)

-- Natural death outranks an accepted request, even before the first pulse.
gid, id = place("fallen")
reload()
group = F.group(gid)
check(lf.folk.leave("fallen"), "accept request before death")
check(F.memberDied(records[id]), "faction registers the death")
records[id] = nil
reload()
group = F.group(gid)
pulse(43000)
check(#events == 3 and not group.oddball.addonLeaving and lf.folk.get("fallen").state == "dead"
    and O.export().retired[owner .. ":fallen"] == "dead",
    "death is not an authored exit")

-- A saved actor whose add-on is absent follows ordinary orphan handling.
gid, id = place("missing")
reload()
check(lf.folk.leave("missing"), "accept request before uninstall")
local actors, stories = assert(F.export()), assert(O.export())
local old, absent = owner .. ":missing", "gone.actor:missing"
actors.groups[gid].oddball.id = absent
stories.seeded[absent], stories.seeded[old] = stories.seeded[old], nil
check(F.restore(actors) and O.restore(stories), "restore without the definition")
group = F.group(gid)
check(O.isMissingAddon(group) and not pulse(45000), "missing definition stays on the orphan path")
check(not O.pulseMissingAddon(group, player, 46000), "missing waits for the unseen interval")
check(O.pulseMissingAddon(group, player, 48000), "missing retires through normal handling")
SC.PeopleStrangers.pulse()
check(#events == 4 and events[4].reason == "addon_missing" and events[4].source == "gone.actor"
    and events[4].id == id, "distinguish the orphan reason from authored leave")

SC_TEST_REPORT = "API_FOLK_DEPARTURE_PASS checks=" .. passed
