-- SPDX-License-Identifier: MIT
local SC, P = LivingFellows, LivingFellows.People
local journal, stageAllowed, ready, actorRecords, tickets, held
local calls, observed, sequence, limit, messages, jobs
local cell, squares = {}, {}
local previousPrint = print
local function report(line)
    if string.find(line, "[people]", 1, true) then messages = messages + 1
    else previousPrint(line) end
end
print = report

function cell:getGridSquare(x, y, z)
    local key = x .. ":" .. y .. ":" .. z
    if not squares[key] then
        local square = { x = x, y = y, z = z, seen = x == 0 and y == 0 }
        function square:getCell() return cell end
        function square:getChunk() return cell end
        function square:isSolid() return false end
        function square:isSolidTrans() return false end
        function square:isFree(checkMoving)
            return self.occupied ~= true and (not checkMoving or self.movingSubject == nil)
        end
        function square:TreatAsSolidFloor() return true end
        function square:isSafeToSpawn() return true end
        function square:getVehicleContainer() return nil end
        function square:isCanSee() return self.seen end
        function square:getMovingObjects()
            local subject = self.zombie or self.movingSubject
            return {
                size = function() return subject and 1 or 0 end,
                get = function() return subject end,
            }
        end
        squares[key] = square
    end
    return squares[key]
end

local player = cell:getGridSquare(0, 0, 0)
function player:getPlayerNum() return 0 end
function getSpecificPlayer(index) if index == 0 then return player end end
SC.GameplayUtil = {
    isSafeSpawnSquare = SC.GameplayUtil.isSafeSpawnSquare,
    call = function(object, key, ...)
        if object and type(object[key]) == "function" then return object[key](object, ...), true end
        return nil, false
    end,
    position = function(square) if square then return square.x, square.y, square.z end end,
    gridSquare = function(x, y, z) return cell:getGridSquare(x, y, z) end,
    isZombie = function(subject) return subject.__zombie == true end,
    isDead = function() return false end,
    config = function(key) assert(key == "maxCompanions"); return limit end,
    nowMs = function() return 1000 end,
    squareOf = function(actor) return actor.square end,
    sameSquare = function(left, right) return left == right end,
    stop = function() return true end,
}
function getGameTime()
    return { getWorldAgeHours = function() return 22 end }
end
SC.Registry = {
    records = function()
        local rows = {}
        for _, row in pairs(actorRecords) do rows[#rows + 1] = row end
        return rows
    end,
    isValidId = function(id) return type(id) == "string" and id:sub(1, 3) == "sc-" end,
    byId = function(id) return actorRecords[id] end,
    idOf = function(actor) return actor.id end,
    isActive = function(actor, id) return actorRecords[id] and actorRecords[id].actor == actor end,
    living = function()
        local actors = {}
        for _, row in pairs(actorRecords) do actors[#actors + 1] = row.actor end
        return actors
    end,
}
SC.Persistence = {
    stagePeopleJournal = function(value)
        if not stageAllowed then return false end
        journal = assert(SC.StableValue.copyStrict(value))
        return true
    end,
    readPeopleJournal = function() return journal end,
    isPending = function(id) return held[id] == true end,
    pendingSnapshot = function()
        local rows = {}
        for id in pairs(held) do rows[id] = { status = "pending" } end
        return rows
    end,
    restoreStatus = function() return ready end,
}
SC.PeopleSetup = {
    validate = function(request)
        if not request.identity then return nil, "spawn_invalid", "identity" end
        return { identity = request.identity }
    end,
    profile = function(id, recruited, source, key)
        return { id = id, recruited = recruited, source = source, key = key }
    end,
}
SC.Actor = {
    checkBridge = function() return true end,
    beginSpawn = function(square, profile)
        sequence = sequence + 1
        local record
        for _, row in pairs(journal.requests) do
            if row.id == profile.id and row.state == "pending" then record = row end
        end
        assert(record and (not profile.key or journal.named[profile.source .. ":" .. profile.key]),
            "native spawn started without an owned durable reservation")
        local ticket = { id = sequence, square = square, profile = profile, pending = true }
        tickets[#tickets + 1] = ticket
        return ticket
    end,
    pollSpawn = function(ticket)
        calls = calls + 1
        if ticket.pending then return nil, "spawn_pending" end
        if ticket.reject then return nil, ticket.reject end
        local profile = ticket.profile
        local actor = { id = profile.id, square = ticket.square }
        local record = { id = profile.id, actor = actor,
            recruited = profile.recruited, source = profile.source, key = profile.key }
        if profile.initialize then
            local prepared, problem = profile.initialize(actor, record)
            -- Match SCActor.finalizeSpawn: a failure reaches the poller as a diagnostic.
            if not prepared then return nil, "actor initialization failed: " .. tostring(problem) end
        end
        actorRecords[profile.id] = record
        return actor, "spawn_ready"
    end,
    cancelSpawn = function(ticket)
        if ticket.refuseCancel then return false, "fixture_native_pending" end
        ticket.cancelled = true
        return true
    end,
}
local searchStep
SC.Navigation = {
    beginBoundedPathSearch = function(square, destination, options)
        assert(options.nodeBudget == 192 and options.reachabilityOnly == true and options.actor == nil,
            "arrival reachability borrowed the player's door keys")
        return { square = square, destination = destination, options = options }
    end,
    resumeBoundedPathSearch = function(job)
        if searchStep then return searchStep(job) end
        if not job.square.seen then return "complete", { job.square, job.destination } end
        return "failed", nil
    end,
    request = function(actor, target)
        actor.square = target
        return true, "fixture_walked_in"
    end,
}
SC.BaseLife = {
    active = function() return {} end,
    assign = function(id, role, duty)
        jobs[id] = { role = role, duty = duty }
        return true
    end,
}
SC.Background = { preferredRole = function() return "medic" end }
SC.Commands = {
    issue = function(id, command)
        assert(command == "move_to" and actorRecords[id].recruited, "neutral issued a recruited order")
        return true
    end,
}
SC.Lifecycle = {
    publishRecruitment = function(id, definition, source, key)
        assert(jobs[id] and definition == nil and source == "test.people" and actorRecords[id].key == key)
        observed = observed + 1
    end,
}

local eventReceipts, initialized, coldReconcile = {}, false, false
SC.Lifecycle.has = function(name) return name == "spawn.finished" end
SC.Lifecycle.notify = function(name, payload)
    assert(name == "spawn.finished")
    assert(journal.requests[payload.request].state == payload.outcome,
        "the public spawn event must follow the durable result")
    if payload.outcome == "spawned" and not coldReconcile then
        assert(initialized, "the public spawn event preceded the completed arrival callback")
        if payload.recruited then
            assert(observed > 0 and jobs[payload.id], "the public spawn event preceded companion recruitment")
        end
    end
    eventReceipts[#eventReceipts + 1] = payload
end

local function reset()
    P.reset()
    eventReceipts, initialized, coldReconcile = {}, false, false
    journal, stageAllowed, ready, actorRecords, tickets, held = nil, true, true, {}, {}, {}
    calls, observed, sequence, limit, messages, jobs = 0, 0, 0, 16, 0, {}
    player.occupied = false
    cell:getGridSquare(5, 0, 0).zombie = nil
end

-- Each request gets its own square. Two arrivals can't share one.
local function request(owner, key, recruited, how)
    return { owner = owner or "test.people", key = key, recruited = recruited ~= false, how = how or "appear",
        at = { x = 5, y = math.min(#tickets, 9), z = 0 }, identity = { gender = "female" } }
end

local function refused(row, expected)
    local handle, reason = P.spawn(row)
    assert(handle == nil and reason == expected, "unexpected refusal " .. tostring(reason))
end

reset()
stageAllowed = false
refused(request(nil, "one"), "spawn_interrupted")
assert(sequence == 0 and #tickets == 0 and P.find("test.people", "one") == nil,
    "failed save dispatched a native actor")
stageAllowed = true
local unsafe = cell:getGridSquare(5, 0, 0)
local seenThreat = { __zombie = true }
function seenThreat:removeFromWorld() error("arrival cleared a zombie from the world") end
function seenThreat:removeFromSquare() error("arrival cleared a zombie from its square") end
setmetatable(seenThreat, { __newindex = function() error("arrival wrote to a zombie") end })
unsafe.zombie = seenThreat
refused(request(nil, "one"), "square_unsafe")
assert(#tickets == 0 and unsafe.zombie == seenThreat, "read-only safety removed the observed zombie")
unsafe.zombie = nil
local far = request()
far.at.x = 35
refused(far, "square_unavailable")
local malformed = request()
malformed.foreign = true
refused(malformed, "spawn_invalid")
isClient = function() return true end
refused(request(), "multiplayer_unsupported")
isClient = function() return false end

local callbacks = 0
local handle = assert(P.spawn(request(nil, "one"), function(result)
    callbacks = callbacks + 1
    assert(result.key == "one" and result.source == "test.people" and result.recruited == true)
    P.pulse()
end))
local ticket = tickets[1]
assert(ticket.profile.key == "one" and P.find("test.people", "one") == ticket.profile.id)
refused(request(nil, "one"), "spawn_key_taken")
P.pulse()
assert(calls == 1 and P.spawnStatus(handle) == "pending")
ticket.pending = false
stageAllowed = false
P.pulse()
assert(calls == 2 and observed == 0 and callbacks == 0 and P.spawnStatus(handle) == "pending")
stageAllowed = true
P.pulse()
assert(calls == 2 and observed == 1 and callbacks == 1 and P.spawnStatus(handle) == "spawned")
assert(jobs[ticket.profile.id].role == "medic" and jobs[ticket.profile.id].duty == false)
stageAllowed = false
assert(not P.markFate(actorRecords[ticket.profile.id], "died"))
assert(P.find("test.people", "one") == ticket.profile.id)
stageAllowed = true
P.pulse()
local absent, fate = P.find("test.people", "one")
assert(absent == nil and fate == "died", "settled fate did not free the named key")
local replacement = assert(P.spawn(request(nil, "one")), "a dead person's key could not be reused")
tickets[2].pending, tickets[2].reject = false, "square_unsafe"
P.pulse()
local _, priorFate = P.find("test.people", "one")
assert(P.spawnStatus(replacement) == "failed" and priorFate == "died",
    "proven failed replacement erased a prior named fate")

reset()
assert(P.spawn(request(nil, "one")) and P.spawn(request(nil, "two")))
refused(request(nil, "three"), "spawn_limit_reached")
assert(P.spawn(request("second.owner", "one")) and P.spawn(request("second.owner", "two")))
refused(request("third.owner", "one"), "spawn_limit_reached")
assert(P.reservedCount() == 4)
tickets[1].refuseCancel = true
assert(P.prepareReset() == false and P.reservedCount() == 4)
tickets[1].refuseCancel = false
assert(P.prepareReset() == true and tickets[1].cancelled)

-- The game creates a person only on an empty square, so a square someone is
-- still arriving on is refused at once and not left to fail later.
reset()
local sameSpot = request(nil, "same_one")
local arriving = assert(P.spawn(sameSpot))
refused(sameSpot, "spawn_key_taken")
sameSpot.key = "same_two"
refused(sameSpot, "square_unsafe")
assert(#tickets == 1 and P.reservedCount() == 1 and P.find("test.people", "same_two") == nil,
    "a taken square kept a reservation or reached the game")
tickets[1].pending, tickets[1].reject = false, "square_unsafe"
P.pulse()
assert(P.spawnStatus(arriving) == "failed" and P.spawn(sameSpot), "a finished arrival kept its square")

reset()
local pair = { x = 0, y = 0, z = 0 }
for index = 1, 2 do
    local entering = request(nil, "pair_" .. index, false, "walk_in")
    entering.at = pair
    assert(P.spawn(entering))
end
assert(tickets[1].square ~= tickets[2].square, "two people walking in were given the same start square")

reset()
limit = 1
assert(P.spawn(request(nil, "one")))
refused(request("second.owner", "other"), "companion_limit_reached")
assert(P.reservedCount() == 1)
reset()
limit = 1
held["sc-existing-pending"] = true
refused(request(), "companion_limit_reached")
assert(#tickets == 0, "an unrelated durable restore did not retain its slot")

reset()
local begin = SC.Actor.beginSpawn
SC.Actor.beginSpawn = function() error("fixture provider exception") end
refused(request(nil, "uncertain"), "spawn_interrupted")
SC.Actor.beginSpawn = begin
refused(request(nil, "uncertain"), "spawn_key_taken")
assert(#tickets == 0 and P.reservedCount() == 1, "an ambiguous request released its named slot")
P.reset()
assert(P.restore())
P.pulse()
assert(messages == 1 and P.reservedCount() == 0 and P.find("test.people", "uncertain") == nil,
    "an ambiguous request was recreated instead of reconciled")

reset()
local delayed = assert(P.spawn(request(nil, "delayed")))
local lost = assert(P.spawn(request(nil, "lost")))
local delayedId, lostId = tickets[1].profile.id, tickets[2].profile.id
local snapshot = assert(P.export())
P.reset()
assert(P.restore(snapshot))
ready = false
P.pulse()
assert(P.spawnStatus(lost) == "pending" and messages == 0)
ready = true
held[delayedId] = true
P.pulse()
assert(P.spawnStatus(delayed) == "pending" and P.spawnStatus(lost) == "failed")
assert(P.find("test.people", "lost") == nil and messages == 1)
assert(journal.requests[lost].id == lostId and journal.requests[lost].reason == "spawn_interrupted")
actorRecords[delayedId] = { id = delayedId, actor = { id = delayedId }, recruited = true,
    source = "test.people", key = "delayed" }
held[delayedId] = nil
P.pulse()
P.pulse()
assert(P.spawnStatus(delayed) == "spawned" and #tickets == 2 and observed == 0 and messages == 1,
    "cold restore duplicated actor creation or gameplay recruitment")

reset()
local firstPending = assert(P.spawn(request("first.owner")))
assert(P.spawn(request("first.owner")))
assert(P.spawn(request("second.owner")))
for index = 4, 73 do
    local completed = assert(P.spawn(request("third.owner")))
    tickets[index].pending, tickets[index].reject = false, "square_unsafe"
    P.pulse()
    assert(P.spawnStatus(completed) == "failed")
end
for index = 1, 3 do
    tickets[index].pending, tickets[index].reject = false, "square_unsafe"
end
P.pulse()
assert(P.spawnStatus(firstPending) == "failed", "late settlement evicted its own result")
local retained = 0
for _ in pairs(journal.requests) do retained = retained + 1 end
assert(retained == 64, "multiple late settlements overflowed the durable history")
P.reset()
assert(P.restore(), "a raw journal without a document did not restore")

reset()
local welcome = request(nil, "occupied_welcome", false, "walk_in")
welcome.at = { x = 0, y = 0, z = 0 }
local firstOrigin = cell:getGridSquare(14, 0, 0)
player.movingSubject, firstOrigin.movingSubject = player, { name = "Other survivor" }
local welcomeHandle = assert(P.spawn(welcome))
assert(tickets[1].square ~= firstOrigin, "walk-in selected an occupied native origin")
assert(journal.requests[welcomeHandle].at.x == 0 and journal.requests[welcomeHandle].at.y == 0,
    "walk-in changed a welcome point occupied by the player")
player.movingSubject, firstOrigin.movingSubject = nil, nil

reset()
local walking = request(nil, "walker", false, "walk_in")
walking.at = { x = 0, y = 0, z = 0 }
player.occupied = true
local walker = assert(P.spawn(walking))
tickets[1].pending = false
P.pulse()
local status, walkerId = P.spawnStatus(walker)
assert(status == "spawned" and actorRecords[walkerId].recruited == false and observed == 0)
local actor = actorRecords[walkerId].actor
assert(P.walkNeutral(actor, { threatCount = 1 }) == nil)
assert(P.walkNeutral(actor, { threatCount = 0 }) == true, "the neutral did not start an ordinary walk")
local arrived, reason = P.walkNeutral(actor, { threatCount = 0 })
assert(arrived and reason == "person_arrived" and P.walkNeutral(actor, {}) == nil)
assert(actor.square ~= player)
assert(actorRecords[walkerId].personStayUntil == 46)
local second = assert(P.spawn(request("test.other", "second", false)))
-- Four add-on strangers at once since 0.27.471, all add-ons together.
assert(P.spawn(request("test.third", "third", false)))
assert(P.spawn(request("test.fourth", "fourth", false)))
refused(request("test.fifth", "fifth", false), "spawn_limit_reached")
tickets[2].pending = false
P.pulse()
assert(P.spawnStatus(second) == "spawned")
local walkerRecord = actorRecords[walkerId]
assert(P.markFate(walkerRecord, "left") and P.personFate(walkerRecord) == "left"
    and P.namedPersonFinished(walkerRecord), "cold restore must see the exact durable named departure")
assert(P.find("test.people", "walker") == nil)
actorRecords[walkerId] = nil
local reuse = assert(P.spawn(request(nil, "walker", false)))
assert(P.spawnStatus(reuse) == "pending" and P.namedPersonFinished(walkerRecord),
    "a previous actor cannot restore under a reused key")

reset()
local orphan = assert(P.spawn(request("missing.owner", "waiting")))
local accepted = assert(P.spawn(request("missing.owner", "existing")))
local orphanId, acceptedId = tickets[1].profile.id, tickets[2].profile.id
local frozen = assert(P.export())
P.reset()
assert(P.restore(frozen))
held[orphanId], held[acceptedId] = true, true
SC.Persistence.pendingPeopleRecord = function(id)
    if id == acceptedId then
        return { id = id, recruited = true, source = "missing.owner", key = "existing" }
    end
    return { id = id, recruited = true, source = "different.owner", key = "waiting" }
end
P.bindOwnerCheck(function(owner) return owner ~= "missing.owner" end)
P.pulse()
P.pulse()
assert(P.spawnStatus(orphan) == "failed" and messages == 1 and #tickets == 2,
    "a missing owner may not defer or dispatch an unresolved native arrival")
assert(P.find("missing.owner", "waiting") == nil
    and P.spawnStatus(accepted) == "spawned" and P.find("missing.owner", "existing") == acceptedId,
    "an already committed companion keeps their original source and key")
P.bindOwnerCheck(nil)
SC.Persistence.pendingPeopleRecord = nil

reset()
local public = assert(P.spawn(request(nil, "published"), function() initialized = true end, true))
assert(journal.requests[public].public == true and #eventReceipts == 0)
tickets[1].pending = false
stageAllowed = false
P.pulse()
assert(#eventReceipts == 0, "failed durable settlement published a spawn event")
stageAllowed = true
P.pulse()
P.pulse()
local success = eventReceipts[1]
assert(#eventReceipts == 1 and success.request == public and success.outcome == "spawned"
    and success.source == "test.people" and success.key == "published" and success.id == tickets[1].profile.id
    and success.reason == nil and success.how == "appear" and success.recruited == true)

local private = assert(P.spawn(request(nil, "private")))
tickets[2].pending, tickets[2].reject = false, "square_unsafe"
P.pulse()
assert(P.spawnStatus(private) == "failed" and #eventReceipts == 1, "private native arrival became a public event")

local pending = assert(P.spawn(request(nil, "lost_public", false), nil, true))
local saved = assert(P.export())
P.reset()
assert(P.restore(saved))
P.bindOwnerCheck(function() return false end)
P.pulse()
P.pulse()
P.bindOwnerCheck(nil)
local failure = eventReceipts[2]
assert(#eventReceipts == 2 and failure.request == pending and failure.outcome == "failed"
    and failure.key == "lost_public" and failure.recruited == false and failure.id == nil
    and failure.reason == "spawn_interrupted" and #tickets == 3,
    "cold missing-owner settlement did not report exactly once without creating an actor")

reset()
assert(P.spawn(request(nil, "neutral_public", false), function()
    initialized = true
    error("fixture post-commit callback failure")
end, true))
tickets[1].pending = false
local okay, reason = pcall(P.pulse)
assert(not okay and tostring(reason):find("fixture post-commit callback failure", 1, true))
P.pulse()
assert(#eventReceipts == 1 and eventReceipts[1].outcome == "spawned" and eventReceipts[1].recruited == false,
    "a post-commit callback error hid or replayed the completed public event")

reset()
local recovered = assert(P.spawn(request(nil, "recovered_public"), nil, true))
local savedPublic = assert(P.export())
local id = tickets[1].profile.id
P.reset()
local malformedPublic = assert(SC.StableValue.copyStrict(savedPublic))
malformedPublic.requests[recovered].public = false
assert(not P.restore(malformedPublic), "invalid public receipt values must not survive a cold load")
assert(P.restore(savedPublic))
actorRecords[id] = { id = id, actor = { id = id }, recruited = true, source = "test.people", key = "recovered_public" }
coldReconcile = true
P.pulse()
P.pulse()
local done = eventReceipts[1]
assert(#eventReceipts == 1 and done.request == recovered and done.id == id and done.outcome == "spawned"
    and observed == 0 and #tickets == 1, "cold exact owned actor did not settle without any new gameplay action")
local completedSaved = assert(P.export())
P.reset()
assert(P.restore(completedSaved))
P.pulse()
assert(#eventReceipts == 1, "an already completed saved request repeated its public event")

-- The arrival checks its square again in profile.initialize, just before the
-- actor appears. Each case passes the request-time checks and then changes the
-- world before the native poll runs initialize.
local function lateRefusal(key, how, change, expected)
    reset()
    local handle = assert(P.spawn(request(nil, key, true, how), nil, true), key .. " request was refused early")
    local ticket = tickets[1]
    local id = ticket.profile.id
    assert(P.find("test.people", key) == id and P.reservedCount() == 1, key .. " was not reserved")
    change(ticket)
    ticket.pending = false
    P.pulse()
    P.pulse()
    local state, why = P.spawnStatus(handle)
    assert(state == "failed" and why == expected, key .. " settled as " .. tostring(state) .. "/" .. tostring(why))
    assert(#eventReceipts == 1 and eventReceipts[1].request == handle and eventReceipts[1].outcome == "failed"
        and eventReceipts[1].reason == expected and eventReceipts[1].id == nil,
        key .. " did not report one failed spawn.finished")
    local found, fate = P.find("test.people", key)
    assert(actorRecords[id] == nil and P.reservedCount() == 0 and found == nil and fate == nil,
        key .. " published an actor or kept its slot or key")
    P.pulse()
    assert(#eventReceipts == 1, key .. " repeated its failed spawn.finished")
    return ticket
end

local lateSquare = cell:getGridSquare(5, 0, 0)
lateRefusal("late_zombie", "appear", function(ticket)
    assert(ticket.square == lateSquare, "fixture: appear did not choose the requested square")
    lateSquare.zombie = seenThreat
end, "square_unsafe")
assert(lateSquare.zombie == seenThreat, "the late safety recheck removed the observed zombie")
lateSquare.zombie = nil

local seenTicket = lateRefusal("late_seen", "walk_in", function(ticket)
    assert(ticket.square.seen ~= true, "fixture: walk_in chose a seen square")
    ticket.square.seen = true
end, "square_unsafe")
seenTicket.square.seen = false

lateRefusal("late_crowd", "appear", function()
    limit = 2
    actorRecords["sc-late-one"] = { id = "sc-late-one", actor = { id = "sc-late-one" }, recruited = true }
    actorRecords["sc-late-two"] = { id = "sc-late-two", actor = { id = "sc-late-two" }, recruited = true }
end, "companion_limit_reached")

lateRefusal("late_provider", "appear", function(ticket)
    -- Even a matching diagnostic from a different source is not an LF refusal.
    ticket.reject = "actor initialization failed: square_unsafe"
end, "spawn_interrupted")

-- A long search for a way in goes on in later frames, a few milliseconds each.
do
    local stamp, clockMs, calls = getTimestampMs, 5000, 0
    -- The game asks a task if it is on only when it starts. After that the
    -- search must switch its own task on and off.
    local scheduler, awake = SC.Scheduler, false
    SC.Scheduler = { setEnabled = function(name, on)
        assert(name == "people-search")
        awake = on
        return true
    end }
    local function tick() if awake then P.searchPulse() end end
    getTimestampMs = function() return clockMs end
    local function slow(turns, found)
        return function(job)
            calls = calls + 1
            assert(job.options.sliceBudgetMs >= 1 and job.options.sliceBudgetMs <= 8, "a slice asked for more than its time")
            clockMs = clockMs + job.options.sliceBudgetMs
            job.turns = (job.turns or 0) + 1
            if job.turns < turns then return "pending" end
            if found then return "complete", { job.square, job.destination } end
            return "failed", nil
        end
    end

    reset()
    searchStep = slow(5, true)
    local began = clockMs
    local handle = assert(P.spawn(request(nil, "slow_way", true, "walk_in")))
    assert(clockMs - began <= 8, "the call itself waited for the search")
    assert(P.searching() and #tickets == 0 and P.spawnStatus(handle) == "pending", "the request waits for its search")
    assert(select(2, P.spawn(request(nil, "slow_way", true, "walk_in"))) == "spawn_key_taken", "the key is held during the search")
    P.pulse()
    assert(P.searching() and #tickets == 0, "the ordinary pulse leaves the search alone")
    for _ = 1, 4 do
        began = clockMs
        tick()
        assert(clockMs - began <= 4, "one slice took too long")
    end
    assert(not P.searching() and #tickets == 1, "the arrival starts once the way is found")
    assert(not awake, "the search task rests afterwards")
    tickets[1].pending = false
    P.pulse()
    assert(P.spawnStatus(handle) == "spawned", "the late arrival completes")

    reset()
    searchStep, calls = slow(3, false), 0
    handle = assert(P.spawn(request(nil, "no_way", true, "walk_in")))
    for _ = 1, 40 do tick() end
    assert(calls == 12 and not P.searching(), "four starts of three slices each, then it gives up: " .. calls)
    P.pulse()
    local state, why = P.spawnStatus(handle)
    assert(state == "failed" and why == "square_unsafe" and #tickets == 0, "no way in fails the request")
    assert(P.find("test.people", "no_way") == nil and P.reservedCount() == 0, "a failed search frees the key and slot")

    -- The same after a clear.
    reset()
    searchStep = slow(3, true)
    local begin, finished = SC.PlaceClearing.begin, SC.PlaceClearing.finished
    SC.PlaceClearing.begin, SC.PlaceClearing.finished = function() return {} end, function() return true end
    local cleared = request(nil, "clear_way", true, "walk_in")
    cleared.clear = 5
    handle = assert(P.spawn(cleared))
    P.pulse()
    assert(P.searching() and awake, "after a clear the search goes on in the background")
    for _ = 1, 4 do tick() end
    assert(not P.searching() and not awake and #tickets == 1, "the arrival starts after its clear and search")
    SC.PlaceClearing.begin, SC.PlaceClearing.finished = begin, finished
    searchStep, getTimestampMs, SC.Scheduler = nil, stamp, scheduler
end

-- A spawn's clear (add-on API): the arrival waits for it, then picks its square
-- against the cleared ground; a clear that leaves a zombie on the spot does
-- not fail the spawn by itself, the usual arrival check does.
local realClearing, realNow = SC.PlaceClearing, SC.GameplayUtil.nowMs
local clears, now = {}, 1000
SC.GameplayUtil.nowMs = function() return now end
SC.PlaceClearing = {
    validRadius = realClearing.validRadius,
    begin = function(area, who)
        local job = { area = area, player = who, done = false }
        clears[#clears + 1] = job
        return job
    end,
    finished = function(job) return job.done end,
}
reset()
for _, value in ipairs({ 0.5, 31, "3", 0 / 0 }) do
    local bad = request(nil, "clear_bad")
    bad.clear = value
    local refusedHandle, why, path = P.spawn(bad)
    assert(refusedHandle == nil and why == "spawn_invalid" and path == "clear" and #clears == 0,
        "a clear outside 1 to 30 m was accepted: " .. tostring(value))
end
local spot = cell:getGridSquare(5, 0, 0)
spot.zombie = seenThreat
local clearing = request(nil, "cleared")
clearing.clear = 12
local clearedHandle = assert(P.spawn(clearing))
assert(#clears == 1 and clears[1].area.x == 5 and clears[1].area.y == 0 and clears[1].area.z == 0
    and clears[1].area.radius == 12 and clears[1].player == player, "the clear covers the requested spot")
assert(#tickets == 0 and P.spawnStatus(clearedHandle) == "pending", "the arrival waits for the clear")
P.pulse()
assert(#tickets == 0, "the arrival still waits while the clear runs")
spot.zombie = nil
clears[1].done = true
P.pulse()
assert(#tickets == 1 and tickets[1].square == spot and P.spawnStatus(clearedHandle) == "pending",
    "after the clear the arrival starts on the cleared spot")
tickets[1].pending = false
P.pulse()
assert(P.spawnStatus(clearedHandle) == "spawned", "the cleared arrival completes")

reset()
clears = {}
spot.zombie = seenThreat
local blocked = request(nil, "blocked")
blocked.clear = 5
local blockedHandle = assert(P.spawn(blocked))
clears[1].done = true
P.pulse()
P.pulse()
local blockedState, blockedReason = P.spawnStatus(blockedHandle)
assert(blockedState == "failed" and blockedReason == "square_unsafe" and #tickets == 0
    and spot.zombie == seenThreat, "a zombie left on the spot fails the arrival through the usual check")
spot.zombie = nil

reset()
clears = {}
local waited = request(nil, "waited")
waited.clear = 5
local waitedHandle = assert(P.spawn(waited))
now = now + 40000
P.pulse()
assert(#tickets == 0, "the arrival waits up to 40 s for its clear")
now = now + 1
P.pulse()
assert(#tickets == 1 and P.spawnStatus(waitedHandle) == "pending", "after 40 s the arrival goes ahead")

reset()
clears = {}
SC.PlaceClearing.begin = function() return nil, "area_unavailable" end
local unclearable = request(nil, "unclearable")
unclearable.clear = 5
assert(P.spawn(unclearable))
P.pulse()
assert(#tickets == 1, "a clear that cannot start lets the arrival go ahead")
SC.PlaceClearing.begin = function(area, who)
    local job = { area = area, player = who, done = false }
    clears[#clears + 1] = job
    return job
end

reset()
clears = {}
local farClear = request(nil, "far_clear")
farClear.clear = 5
farClear.at.x = 35
refused(farClear, "square_unavailable")
assert(#clears == 0, "a spot out of reach is refused before any clear")

reset()
clears = {}
local walkClear = request(nil, "walk_clear", false, "walk_in")
walkClear.at = { x = 0, y = 0, z = 0 }
walkClear.clear = 8
player.occupied = true
local walkHandle = assert(P.spawn(walkClear))
assert(journal.requests[walkHandle].at.x == 0, "the spot is kept as asked while the clear runs")
clears[1].done = true
P.pulse()
assert(#tickets == 1 and journal.requests[walkHandle].at.x == 1 and journal.requests[walkHandle].at.y == 0,
    "a walk-in records the welcome square it chose after the clear")
player.occupied = false
SC.PlaceClearing, SC.GameplayUtil.nowMs = realClearing, realNow

print = previousPrint
SC_TEST_REPORT = "PEOPLE_ARRIVALS_PASS journal_before_native=true named_capacity=true cold_reconcile=true neutral_walk=true late_recheck=true spawn_clear=true"
