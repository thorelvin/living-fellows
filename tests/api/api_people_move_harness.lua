-- SPDX-License-Identifier: MIT
-- Exercise both public surfaces, the real stranger and Folk updates and
-- session cleanup. The fixture supplies the loaded tiles and path receipts.
local SC = LivingFellows
local F, U, Host, Control = SC.TestFixture, SC.GameplayUtil, SC.ApiHost, SC.CompanionControl
function require() return true end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end
local owner = assert(SC.API.addon({ id = "walk.one", name = "Walk one", version = "1", api = "1.0" }))
local other = assert(SC.API.addon({ id = "walk.two", name = "Walk two", version = "1", api = "1.0" }))
local people, companions = owner.people, owner.companions
local reached, ended, leaked = {}, {}, 0
assert(owner.events.on("move.reached", function(row) reached[#reached + 1] = row end))
assert(owner.events.on("move.finished", function(row) ended[#ended + 1] = row end))
assert(other.events.on("move.reached", function() leaked = leaked + 1 end))
assert(other.events.on("move.finished", function() leaked = leaked + 1 end))
local function point(x) return { x = x, y = 1, z = 0 } end
check(select(2, people.moveTo("sc-guest", point(2))) == "api_unavailable", "moves wait for the world")
SC.State = { active = false }
assert(Host.seal())
SC.State.active = true
local deliver
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) deliver = callback; return true end,
    unregister = function() deliver = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function pulse(ms)
    SC_TEST_CLOCK = SC_TEST_CLOCK + (ms or 100)
    Control.pulse()
    for _ = 1, 20 do
        if not deliver then return end
        local _, _, more = deliver(nil, 1000)
        if not more then return end
    end
end
U.playMs = function() return SC_TEST_CLOCK end
local player = F.actor("player", 0, 1)
function getSpecificPlayer() return player end
local function person(name, source, factionId)
    local id = "sc-" .. name
    local recruited = not source and not factionId
    local actor = F.actor(id, 1, 1, { recruited = recruited })
    function actor:isMoving() return false end
    local record = { id = id, actor = actor, recruited = recruited, source = source,
        personStayUntil = source and 1 or nil, factionId = factionId, state = {}, runtime = {} }
    F.registry[id] = record
    return record, actor
end
local guest, actor = person("guest", "walk.one")
local mate = person("companion")
local localFolk, walker = person("folk", nil, "village")
local resident = person("resident", nil, "house")
local bandit = person("bandit", nil, "camp")
local house = { x = 1, y = 1, z = 0 }
local group = { id = "village", oddball = { id = "walk.one:folk", site = { spawn = house } },
    house = { anchor = house }, standing = "Wary" }
local function membership(record, home)
    return { group = home, member = { actorId = record.id } }
end
local members = {
    [localFolk.id] = membership(localFolk, group),
    [resident.id] = membership(resident, { addon = { id = "walk.one:household" } }),
    [bandit.id] = membership(bandit, { addon = { id = "walk.one:gang" }, archetype = "bandit_camp" }),
}
group.oddball.spawned = true
group.members = { members[localFolk.id].member }
SC.Persistence = { isPending = function() return false end, pendingRestoreStatus = function() return nil end }
SC.Factions.affiliation = function(entry) return members[entry.id] end
SC.Oddballs = { folkRecord = function(id)
    if id == group.oddball.id then return { appeared = true, group = group } end
end }
local current, requests, cancelled, threats = {}, {}, 0, {}
SC.Senses.cached = function(subject) return threats[subject] end
SC.Navigation = {
    status = function(subject) return current[subject] end,
    cancel = function(subject)
        current[subject] = nil
        cancelled = cancelled + 1
        return true
    end,
    request = function(subject, square, _, intent)
        requests[#requests + 1] = { actor = subject, square = square, exact = intent.requireSameSquare }
        current[subject] = { target = U.squareKey(square), action = intent.action, phase = "moving" }
        return true, "walking"
    end,
}
local function at(subject, x) subject.square = U.gridSquare(x, 1, 0) end
local function update() return SC.Encounter.update(actor, player, guest.runtime) end
local function status(handle, state, why, index)
    local actual, reason, stop = people.moveStatus(handle)
    return actual == state and reason == why and stop == (index or 1)
end
local function refused(who, why)
    return select(2, people.moveTo(who.id, point(4))) == why
end

check(refused(resident, "person_not_found"), "household membership is not Folk ownership")
check(refused(bandit, "person_not_found"), "camp membership is not Folk ownership")
check(select(2, other.people.moveTo(guest.id, point(4))) == "person_not_found", "foreign stranger")
check(select(2, other.people.moveTo(localFolk.id, point(4))) == "person_not_found", "foreign Folk")
localFolk.source = "walk.two"
check(select(2, other.people.moveTo(localFolk.id, point(4))) == "person_not_found", "Folk definition owner wins")
localFolk.source = nil
members[localFolk.id].member.hibernated = true
check(refused(localFolk, "person_not_found"), "sleeping Folk cannot walk")
members[localFolk.id].member.hibernated = nil
group.oddball.addonActorId = "sc-replacement"
check(refused(localFolk, "person_unavailable"), "a replacement body cannot claim the original Folk")
group.oddball.addonActorId = localFolk.id
group.oddball.addonLeaving = localFolk.id
check(refused(localFolk, "person_busy"), "accepted Folk departure owns the actor")
group.oddball.addonLeaving = nil
group.standing = "Hostile"
check(refused(localFolk, "person_unavailable"), "hostile Folk cannot walk")
group.standing = "Wary"
check(select(2, people.moveTo(mate.id, point(4), nil, false)) == "person_not_found"
    and select(2, companions.moveTo(guest.id, point(4), nil, true)) == "companion_not_found",
    "extra arguments cannot select the other surface")
check(select(2, people.moveTo(guest.id, { x = 2.5, y = 1, z = 0 })) == "move_invalid"
    and select(2, people.moveTo(guest.id, point(4), true)) == "move_invalid", "target and callback rules")
threats[actor] = { threatCount = 1 }
check(refused(guest, "danger_nearby"), "danger refuses the initial request")
threats[actor] = { threatCount = 0, humanThreat = {} }
check(refused(guest, "danger_nearby"), "human threats also take priority")
threats[actor] = nil
-- An ordinary visit would expire after two seconds unseen. Check the
-- actual active and pending departure clocks independently of movement.
local function expires(record)
    local oldClock, oldVisibility = getGameTime, U.canSee
    getGameTime = function() return { getWorldAgeHours = function() return 10 end } end
    U.canSee = function() return false end
    local first = SC.PeopleStrangers.pendingDeparture(record, player)
    SC_TEST_CLOCK = SC_TEST_CLOCK + 2100
    local reason = SC.PeopleStrangers.pendingDeparture(record, player)
    U.canSee, getGameTime = oldVisibility, oldClock
    return first or reason
end
local ordinary = person("short", "walk.one")
check(expires(ordinary) == "stay_ended", "a normal stay still expires")
-- Start an assignment during the two-second unseen countdown. Neither a
-- stop nor an explicit departure may inherit the old visit's head start.
do
    local previousClock, previousVisibility = getGameTime, U.canSee
    getGameTime = function() return { getWorldAgeHours = function() return 10 end } end
    U.canSee = function() return false end
    local waiting = person("waiting", "walk.one")
    local function due() return SC.PeopleStrangers.pendingDeparture(waiting, player) end
    assert(not due())
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
    local resumed = assert(people.moveTo(waiting.id, point(2)))
    U.canSee = function() return true end
    SC_TEST_CLOCK = SC_TEST_CLOCK + 2100
    assert(not due() and people.stopMove(resumed))
    U.canSee = function() return false end
    check(not due(), "an interrupted assignment starts a fresh unseen countdown")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1500
    assert(people.leave(waiting.id))
    SC_TEST_CLOCK = SC_TEST_CLOCK + 510
    check(not due(), "a new departure starts a fresh unseen countdown")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 2100
    check(due() == "addon_leave", "a continuous unseen departure still completes")
    U.canSee, getGameTime = previousVisibility, previousClock
    pulse(0)
    ended = {}
end
local scene = { people = { guest = guest.id }, beats = { { wait = 1 } } }
local sceneHandle = assert(people.playScene(scene))
check(refused(guest, "person_busy"), "scene owns its person")
assert(people.stopScene(sceneHandle))
local heard, completed = 0, 0
Control.bindStopTalk(function(ownerId, id, say)
    check(ownerId == "walk.one" and id == guest.id and say == "Here.", "route line goes to its owner")
    heard = heard + 1
    return "said"
end)
local route = { points = { { x = 3, y = 1, z = 0, say = "Here.", wait = 1 }, point(6) } }
local handle = assert(people.moveTo(guest.id, route, function(row)
    if guest.personPost and guest.personPost.x == 6 and row.outcome == "arrived"
        and people.moveStatus(row.handle) == "arrived" then completed = completed + 1 end
end))
route.points[1].x = 7
check(status(handle, "pending") and Control.movingPerson(guest.id) and not guest.recruited, "walk without recruiting")
check(refused(guest, "person_busy") and not SC.PeopleStrangers.canRecruit(guest), "active walk cannot be replaced")
check(not expires(guest), "ordinary expiry cannot interrupt a walk")
check(select(2, people.playScene(scene)) == "person_busy", "moving person cannot start a scene")
check(select(2, people.escort(guest.id, { at = point(4), radius = 1 })) == "person_busy"
    and select(2, people.standoff({ guest.id }, { take = "toll" })) == "person_busy"
    and select(2, people.leave(guest.id)) == "person_busy", "active walk excludes escort, standoff and leave")
check(select(2, companions.moveStatus(handle, true)) == "move_not_found"
    and select(2, companions.stopMove(handle, true)) == "move_not_found"
    and select(2, other.people.moveStatus(handle)) == "move_not_found"
    and select(2, other.people.stopMove(handle)) == "move_not_found", "only the owner and surface can inspect or stop")
assert(update())
check(#requests == 1 and requests[1].square.x == 3 and requests[1].exact, "encounter walks to the detached first tile")
assert(SC.Positioning.beginConversation(actor, player, { timeoutMs = 100000 }))
pulse(50000)
check(cancelled == 1 and status(handle, "pending"), "conversation pauses the lease and deadline")
assert(update())
check(#requests == 1 and heard == 0, "conversation issues no steps")
SC.Positioning.cancelConversation(actor, "done")
pulse(0)
check(status(handle, "pending"), "the conversation did not spend the route timeout")
assert(update())
check(#requests == 2, "walk resumes after the conversation")
at(actor, 3)
threats[actor] = { threatCount = 1 }
pulse()
check(heard == 0 and status(handle, "pending")
    and Control.updatePerson(actor, threats[actor]) == nil, "defense wins over a stop")
threats[actor] = nil
pulse()
check(heard == 1 and #reached == 1 and reached[1].point == 1 and reached[1].handle == handle
    and reached[1].talk == "said" and not guest.personPost, "intermediate stop speaks once without a post")
assert(SC.Positioning.beginConversation(actor, player, { timeoutMs = 5000 }))
pulse(2000)
SC.Positioning.cancelConversation(actor, "done")
pulse(900)
check(status(handle, "pending") and heard == 1, "talk also pauses a stop's wait")
pulse(100)
check(status(handle, "pending", nil, 2), "second leg starts after the wait")
assert(update())
check(requests[#requests].square.x == 6, "second leg uses its own tile")
at(actor, 6)
pulse()
check(status(handle, "arrived", nil, 2) and completed == 1 and not Control.movingPerson(guest.id)
    and guest.personPost.x == 6 and not guest.recruited, "final post committed before callback")
check(#reached == 2 and reached[2].point == 2 and #ended == 1 and ended[1].outcome == "arrived"
    and ended[1].id == guest.id and ended[1].handle == handle and leaked == 0, "events reach only the owner")
at(actor, 5)
local sent = #requests
assert(update())
check(#requests == sent + 1 and requests[#requests].square.x == 6 and requests[#requests].exact,
    "stranger returns to post after displacement")
local prior = guest.personPost
check(not expires({ id = guest.id, source = guest.source, personPost = prior, personStayUntil = 1,
    position = prior, recruited = false }), "the pending visitor is safe after the original stay ends")
check(not expires(guest), "the restored post overrides the ordinary stay")
SC.PeopleStrangers.bindOwnerCheck(function() return false end)
check(expires(guest) == "addon_missing", "a missing owner still releases the posted visitor")
SC.PeopleStrangers.bindOwnerCheck(nil)
local stopped = assert(people.moveTo(guest.id, point(2)))
assert(update())
local before = cancelled
check(people.stopMove(stopped) and status(stopped, "interrupted", "move_stopped") and cancelled == before + 1
    and guest.personPost == prior and not people.stopMove(stopped), "stop cancels its lease once and keeps the last post")
local defending = assert(people.moveTo(guest.id, point(2)))
assert(update())
current[actor].action = "seek_cover"
before = cancelled
check(people.stopMove(defending) and cancelled == before and current[actor].action == "seek_cover",
    "stopping a move leaves a defensive lease to the same square intact")
local loop = assert(people.moveTo(guest.id, { loop = true, points = { point(2), point(5) } }))
at(actor, 2)
pulse()
at(actor, 5)
pulse()
check(status(loop, "pending") and select(4, people.moveStatus(loop)) == 2 and guest.personPost == prior,
    "another round of a loop does not publish a permanent post")
assert(people.stopMove(loop))
local failed = assert(people.moveTo(guest.id, point(2)))
assert(update())
current[actor].phase = "failed"
pulse()
check(status(failed, "failed", "no_path") and guest.personPost == prior, "failed path never replaces the post")
local late = assert(people.moveTo(guest.id, point(2)))
pulse(60000)
check(status(late, "failed", "move_timed_out") and guest.personPost == prior, "deadline without Talk still expires")

local style = SC.FolkMoves.style("pace", { post = function() return house end })
local function folkUpdate()
    return style.update(walker, player, {}, style.intentFor(walker, player, {}, group), group)
end
local journey = assert(people.moveTo(localFolk.id, point(5)))
assert(folkUpdate())
check(requests[#requests].actor == walker and requests[#requests].square.x == 5
    and style.intentFor(walker, player, { threatCount = 1 }, group).mode == "zombie_defense", "Folk walk cedes to defense")
at(walker, 5)
pulse()
check(status(journey, "arrived") and group.oddball.movePost.x == 5 and group.oddball.site.spawn == house
    and group.house.anchor == house and house.x == 1, "Folk post leaves the original home intact")
at(walker, 4)
sent = #requests
assert(folkUpdate())
check(#requests == sent + 1 and requests[#requests].square.x == 5 and requests[#requests].exact,
    "non-route Folk stay on the chosen tile")
local lost = assert(people.moveTo(localFolk.id, point(2)))
members[localFolk.id].member.departed = true
pulse()
check(status(lost, "interrupted", "person_lost") and group.oddball.movePost.x == 5, "lost Folk cannot finish")
-- One owner can order a recruited companion and a stranger at the same time.
-- Each surface keeps its own journal even when the other one fills.
local mateState = SC.Commands.peek(mate.actor)
mateState.order = "follow"
local partner = assert(companions.moveTo(mate.id, point(3)))
local aborted = assert(people.moveTo(guest.id, point(2)))
check(select(2, people.moveStatus(partner, false)) == "move_not_found"
    and select(2, people.stopMove(partner, false)) == "move_not_found"
    and companions.moveStatus(partner) == "pending", "people cannot reach companion handles with extra arguments")
check(companions.stopMove(partner) and status(aborted, "pending"), "stopping a companion leaves the stranger walking")
assert(people.stopMove(aborted))
for _ = 1, 32 do
    local short = assert(people.moveTo(guest.id, point(4)))
    assert(people.stopMove(short))
    pulse(0)
end
check(select(2, people.moveStatus(aborted)) == "move_not_found" and companions.moveStatus(partner) == "interrupted"
    and select(2, people.moveStatus(partner)) == "move_not_found",
    "people history evicts only the oldest people entries")
aborted = assert(people.moveTo(guest.id, point(2)))
assert(update())
Control.reset()
check(select(2, people.moveStatus(aborted)) == "move_not_found" and Control.activeCount() == 0
    and guest.personPost == prior, "reload drops the unfinished walk and keeps the completed one")
local fired = false
local disabled = assert(people.moveTo(guest.id, point(2), function() fired = true end))
Control.dropOwner("walk.one", false)
pulse()
check(status(disabled, "pending"), "disabling companions leaves the person's walk active")
Control.dropOwner("walk.one", true)
pulse()
check(status(disabled, "interrupted", "addon_disabled") and not fired and guest.personPost == prior,
    "disabling people releases only its walk without calling the owner")
check(people.leave(guest.id) and not guest.personPost, "explicit departure releases the post")
SC_TEST_REPORT = "API_PEOPLE_MOVE_PASS checks=" .. checks
