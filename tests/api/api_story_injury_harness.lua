-- SPDX-License-Identifier: MIT
-- The provider and the map are fixtures. The story choice, people ledger,
-- actor finalization, registry, orders, injury and public views are real.
local SC = LivingFellows
local API, Host, S, P, G = SC.API, SC.ApiHost, SC.Scenarios, SC.People, SC.Registry
local checks = 0
local function check(ok, why)
    checks = checks + 1
    assert(ok, "story injury " .. checks .. ": " .. why)
end
local function yes() return true end
local function no() return false end
local function empty() return {} end
local function none() end
local square = { getX = function() return 22 end, getY = function() return 14 end,
    getZ = function() return 0 end, TreatAsSolidFloor = yes, isSafeToSpawn = yes, isFree = yes }
local home = { getX = function() return 21 end, getY = square.getY, getZ = square.getZ }
local player = { getX = home.getX, getY = home.getY, getZ = home.getZ,
    getSquare = function() return home end, getCurrentSquare = function() return home end,
    getVehicle = none, isDead = no }
function getSpecificPlayer(slot) if slot == 0 then return player end end
function getGameTime()
    return { getWorldAgeHours = function() return 2 end, getStartTimeOfDay = function() return 9 end }
end
local U = SC.GameplayUtil
U.gridSquare = function(x,y,z) if x == 22 and y == 14 and z == 0 then return square end end
U.edgeBlocked, U.isClearActorSpawnSquare, U.isSafeSpawnSquare = no, yes, yes
U.squareOf = function(a) return a:getCurrentSquare() end
SC.SpawnSafety.checkArrival = yes
local data, journal
ModData = { get = function(k) return data[k] end, add = function(k,v) data[k] = v return true end }
SC.Persistence = { restoreStatus = yes, hasWorldHistory = no, lastDocument = none, pendingSnapshot = empty,
    isPending = no, stagePeopleJournal = function(value) journal = assert(SC.StableValue.copyStrict(value)) return true end,
    readPeopleJournal = function() return journal end }
SC.UI = { describeSnapshotEntry = function(actor)
    return { actor = actor, id = G.idOf(actor), name = "Ada", alive = true, health = 100, order = "stay" }, false
end }
BodyPartType = { LowerLeg_R = "LowerLeg_R", LowerLeg_L = "LowerLeg_L" }
local mode, current, events, requests, removes, reveals, established, sawMarker, pickups
local function leg(name)
    local part = { time = 0, writes = 0, splint = false, factor = 0 }
    function part:getType() return name end
    function part:getFractureTime() return self.time end
    function part:setFractureTime(time)
        self.writes = self.writes + 1
        local entry = G.byId(G.idOf(current))
        self.owned = entry and entry.actor == current and entry.recruited and entry.source == "qa.home"
            and entry.key == "partner" and not entry.rescueLeg and reveals == 0
        if mode == "throw" then error("native write failed") end
        if mode ~= "noop" then self.time = mode == "coerced" and 29 or time end
    end
    function part:isSplint() return self.splint end
    function part:getSplintFactor() return self.factor end
    return part
end
local provider = { testOnly = true, kind = "iso-companion", directNative = true }
function provider:requestSpawn(at)
    requests = requests + 1
    local body = { LowerLeg_R = leg("LowerLeg_R"), LowerLeg_L = leg("LowerLeg_L") }
    function body:getBodyPart(which) return self[which] end
    local a = { data = {}, __class = "IsoPlayer", right = body.LowerLeg_R, left = body.LowerLeg_L,
        owned = true, getBodyDamage = function() return body end, getVisual = empty,
        getXp = empty, getMoodles = empty, getEmitter = empty, isDead = no, getVehicle = none,
        getX = at.getX, getY = at.getY, getZ = at.getZ, getCurrentSquare = function() return at end,
        isMoving = no, holds = 0 }
    function a:holdCompanionInjury() self.holds = self.holds + 1 return true end
    function a:getModData() return self.data end
    if mode == "prior" then a.right.time = 7 end
    if mode == "splinted" then a.right.splint = true end
    if mode == "different" then body.LowerLeg_R = a.left end
    current = a
    return requests
end
function provider:pollSpawn() return current end
function provider:isActor(actor) return actor == current and actor.owned end
function provider:validate(actor) return self:isActor(actor) and mode ~= "badowner" end
function provider:stop() return mode ~= "busy" and mode ~= "retained" end
function provider:remove(actor)
    removes = removes + 1
    if mode == "retained" and removes == 1 then return false end
    actor.owned = false
    return true
end
function provider:reveal(actor)
    reveals = reveals + 1
    local entry = G.byId(G.idOf(actor))
    established = entry and entry.rescueLeg
    return true
end
assert(SC.Actor._setProviderForTests(provider))
local restoreOrders = SC.Commands.restore
SC.Commands.restore = function(actor, entry)
    sawMarker = entry.rescueLeg
    if mode == "orders" then return false, "fixture" end
    return restoreOrders(actor, entry)
end
local owner = assert(API.addon({ id = "qa.home", name = "Home", version = "1", api = "1.0" }))
local other = assert(API.addon({ id = "qa.other", name = "Other", version = "1", api = "1.0" }))
local function person(side, how)
    return { key = "partner", identity = { gender = "female", forename = "Ada", surname = "Voss" },
        fracture = side, how = how }
end
local function story(side, how)
    return { name = "home", label = "Home", description = "Together.", people = { person(side, how) } }
end
for _, bad in ipairs({ "Right", "shin", false, 30, {} }) do
    local ok, reason, path = owner.scenarios.define(story(bad))
    check(ok == false and reason == "scenario_invalid" and path == "people[1].fracture", "invalid side")
end
local ok, why, path = owner.scenarios.define(story("right", "walk_in"))
check(ok == false and why == "scenario_invalid" and path == "people[1].how", "no walk-in for an injury")
local declaration = story("right")
check(owner.scenarios.define(declaration), "initial injury registered")
declaration.people[1].fracture = "left"
check(owner.events.on("scenario.started", function(e) events[#events + 1] = e end), "started event")
check(owner.events.on("companion.recruited", function() pickups = pickups + 1 end), "recruitment event")
local second = story("left", "appear")
second.name = "left"
check(owner.scenarios.define(second), "left leg registered")
SC.State = { active = false }
assert(Host.seal())
S.bindHost(Host.save.field("scenario", { depth = 4, entries = 64 }), Host.peopleOwnerPresent)
P.bindOwnerCheck(Host.peopleOwnerPresent)
SC.State.active = true
local deliver
Host.events.startRuntime({ register = function(_,_,_,run) deliver = run return true end,
    unregister = none, lowestStockPriority = function() return 20 end })
local function reload(ledger)
    P.reset()
    assert(P.restore(ledger))
    SC.Lifecycle.notify("persistence-after-restore")
    S.start()
end
local function start(fault, name)
    P.reset()
    G.reset()
    data, journal, current, events, requests, removes, reveals, established = {}, nil, nil, {}, 0, 0, 0, nil
    mode, sawMarker, pickups = fault, nil, 0
    provider.kind = fault == "alternate" and "experimental-npc-player" or "iso-companion"
    reload(nil)
    if name ~= false then assert(S.choose("qa.home:" .. (name or "home"))) end
end
local function pulse(count)
    for i = 1,count do
        SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
        P.pulse()
        S.pulse()
        deliver(SC_TEST_CLOCK, 3)
    end
end
local function direct(side)
    local request = person(side, "appear")
    request.at, request.recruited = { x = 22, y = 14, z = 0 }, true
    return owner.people.spawn(request)
end
start()
check(select(2, direct("right")) == "spawn_invalid", "public spawns forbid a fracture")
check(select(2, direct()) == "spawn_key_taken", "reserved before the first pulse")
pulse(5)
local id = owner.people.find("partner")
check(id and requests == 1 and reveals == 1 and established == "right", "marked before reveal")
check(#events == 1 and events[1].people[1].id == id, "one successful outcome")
local holds = current.holds
local snap = owner.people.get(id)
check(snap and snap.injury and snap.injury.part == "LowerLeg_R", "owner sees the correct part")
local part = current.right
local info = snap.injury
check(sawMarker == "right" and part.owned and part.writes == 1 and current.left.writes == 0
    and pickups == 1, "one registered injury precedes order restoration and publication")
local command = SC.Commands.peekExisting(current)
check(command.order == "stay" and command.anchor.x == 22 and command.anchor.y == 14, "posted on the arrival square")
check(info.fractureTime == 30 and info.mobility == "down" and info.splinted == false and info.splintFactor == 0,
    "initial injury reports native values")
check(not other.people.get(id).injury, "foreign owner sees no injury")
info.mobility, info.fractureTime = "assisted", 0
check(owner.people.get(id).injury.mobility == "down" and part.time == 30, "fresh detached injury")
part.factor = 0.5
check(owner.people.get(id).injury.splintFactor == 0 and owner.people.get(id).injury.mobility == "down",
    "a leftover factor with no splint is ineffective")
part.time, part.splint, part.factor = 28.25, true, 0.5
info = owner.people.get(id).injury
check(info.mobility == "assisted" and info.splinted and info.fractureTime == 28.25 and info.splintFactor == 0.5,
    "real support on a continuing injury")
part.factor = 0
check(owner.people.get(id).injury.mobility == "down", "a splint without support cannot enable walking")
part.factor = math.huge
check(not owner.people.get(id).injury, "unreadable support is omitted")
part.factor = 0.5
check(holds > 0 and current.holds == holds, "a read leaves the actor controls alone")
mode = "badowner"
check(not owner.people.get(id).injury, "invalid native ownership hides the injury")
mode = nil
local entry = G.byId(id)
entry.key = "other"
check(not owner.people.get(id).injury, "a mismatched named ledger hides the injury")
entry.key = "partner"
entry.runtime.inactive = true
local inactive = owner.people.get(id)
check(not inactive or not inactive.injury, "inactive character has no published injury")
entry.runtime.inactive = nil
check(data.LF_AddonsV1.scenario.people[1].fracture == nil, "drop initial instructions after joining")
reload(P.export())
pulse(5)
check(owner.people.find("partner") == id and requests == 1 and reveals == 1 and part.writes == 1
    and owner.people.get(id).injury.fractureTime == 28.25 and #events == 1, "no reinjury on saved answer")
part.time = 0
check(not owner.people.get(id).injury and G.byId(id).rescueLeg == "right", "read does not clear a healed marker")
start(nil, "left")
pulse(5)
check(current.left.time == 30 and current.right.writes == 0 and established == "left", "left leg only")
do
    local person = owner.people.get(owner.people.find("partner"))
    check(person and person.injury and person.injury.part == "LowerLeg_L"
        and person.injury.fractureTime == 30 and person.injury.mobility == "down",
        "the owner reads the left lower leg on arrival")
end

start()
local function waiting() return data.LF_AddonsV1.scenario.people[1] end
check(waiting().fracture == "right", "pending answer keeps the selected side")
waiting().fracture = "left"
reload(P.export())
pulse(5)
check(established == "left" and current.left.writes == 1 and current.right.writes == 0,
    "the saved side wins over a changed add-on")
start()
waiting().fracture = nil
reload(P.export())
pulse(5)
check(reveals == 1 and not established and current.right.writes == 0
    and not owner.people.get(owner.people.find("partner")).injury,
    "no retroactive injury for an older waiting answer")
start()
waiting().fracture = "r"
reload(P.export())
pulse(5)
check(select(2, S.current()) == "not_offered" and requests == 0, "malformed pending side never applied")

start(nil, false)
assert(direct())
pulse(3)
check(select(2, S.choose("qa.home:home")) == "spawn_key_taken"
    and current.right.writes == 0 and not G.byId(G.idOf(current)).rescueLeg and requests == 1,
    "pre-existing named companion cannot be injured")

-- Model an approved fixed post on disk. Unlike spotNear's used square,
-- the same exact post is rechecked for a legitimate transient retry.
start("orders")
data.LF_AddonsV1.scenario.site = true
waiting().at = { x = 22, y = 14, z = 0 }
reload(P.export())
pulse(2)
local discarded = current
check(sawMarker == "right" and discarded.right.writes == 1 and not discarded.owned and G.count() == 0
    and not owner.people.find("partner") and waiting().fracture == "right"
    and #events == 0 and reveals == 0 and pickups == 0, "orders refused after marking, rollback retains the plan")
mode = nil
pulse(8)
check(requests == 2 and G.count() == 1 and current ~= discarded and current.right.writes == 1
    and not discarded.owned and #events == 1 and pickups == 1 and reveals == 1,
    "only the replacement is published after retry")

for _, failure in ipairs({ "prior", "splinted", "different", "alternate", "badowner",
    "absent", "throw", "noop", "coerced", "busy", "retained" }) do
    start(failure)
    pulse(1)
    if failure == "absent" then P.bindOwnerCheck(no) end
    pulse(1)
    P.bindOwnerCheck(Host.peopleOwnerPresent)
    if failure == "absent" or failure == "alternate" or failure == "badowner" then
        check(current.right.writes == 0, "no change when not owned " .. failure)
    end
    if failure == "retained" then
        local pending = G.byId(G.idOf(current))
        check(pending and pending.runtime.inactive and pickups == 0 and reveals == 0
            and #events == 0 and SC.Actor.ownershipSnapshot().tickets == 1, "removal retry keeps one hidden ticket")
    end
    pulse(6)
    local result = events[1] and events[1].people[1]
    check(requests == 1 and #events == 1 and result.outcome == "failed" and result.reason == "spawn_invalid"
        and current.owned == false and reveals == 0 and pickups == 0 and G.count() == 0
        and not owner.people.find("partner") and SC.Actor.ownershipSnapshot().tickets == 0, "rollback " .. failure)
end
SC_TEST_REPORT = "API_STORY_INJURY_KAHLUA_PASS checks=" .. checks
print(SC_TEST_REPORT)
