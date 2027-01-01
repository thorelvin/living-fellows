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
do
    local function invalidBed(side, point, suffix)
        local invalid = story(side)
        invalid.people[1].bed = point
        local ok, why, path = owner.scenarios.define(invalid)
        check(ok == false and why == "scenario_invalid" and path == "people[1].bed" .. suffix,
            "invalid bed " .. suffix)
    end
    invalidBed(nil, { x = 21, y = 14, z = 0 }, "")
    invalidBed("right", false, "")
    invalidBed("right", { x = 21.1, y = 14, z = 0 }, ".x")
    invalidBed("left", { x = 21, y = 14 }, ".z")
    invalidBed("right", { x = 21, y = 14, z = 0, move = true }, "")
end
local declaration = story("right")
declaration.people[1].bed = { x = 21, y = 14, z = 0 }
check(owner.scenarios.define(declaration), "initial injury registered")
declaration.people[1].fracture = "left"
declaration.people[1].bed.x = 99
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
local bindBed, seenBed = SC.Rescue.tryBed, nil
local originalDialogue, firstLine = SC.Dialogue, nil
SC.Dialogue = { reserveOpening = function(actor) firstLine = actor end }
SC.Rescue.tryBed = function(entry, point)
    if entry and entry.actor == current and entry.rescueLeg == "right" and reveals == 0 then seenBed = point end
    return bindBed(entry, point)
end
start()
check(select(2, direct("right")) == "spawn_invalid", "public spawns forbid a fracture")
check(select(2, direct()) == "spawn_key_taken", "reserved before the first pulse")
pulse(5)
local id = owner.people.find("partner")
check(id and requests == 1 and reveals == 1 and established == "right", "marked before reveal")
check(firstLine == current, "ordinary chatter waits for the injured companion's opening")
check(seenBed and seenBed.x == 21 and seenBed.y == 14 and seenBed.z == 0
    and G.byId(id).patientBed == nil, "copied optional bed tried once, missing bed keeps the seated patient")
SC.Rescue.tryBed, SC.Dialogue = bindBed, originalDialogue
check(#events == 1 and events[1].people[1].id == id, "one successful outcome")
local holds = current.holds
local snap = owner.people.get(id)
check(snap and snap.injury and snap.injury.part == "LowerLeg_R", "owner sees the correct part")
local part = current.right
-- The patient's chart is a read-only result of an observed action.
-- The fixture models stock supply removal and guarded native state changes.
do
    local care, actor = SC.PatientCare, current
    local function read() return owner.people.get(id).care end
    actor.left.bandaged = no
    function part:bandaged() return self.dressed == true end
    function part:bleeding() return self.open == true end
    function part:getBandageType() return self.dressing end
    function part:getSplintItem() return self.support end
    local function stockStart(a) a.started = true return "started" end
    local function stockStop(a) a.stopped = true return "stopped" end
    local function stockComplete(a)
        a.calls = (a.calls or 0) + 1
        if a.skip then return true end
        if a.spentOnly then
            a.plank.held, a.bodyPart.support = false, a.plank:getFullType()
            return true
        end
        if a.lost then a.lost.held = false end
        local v = a.item or a.plank
        if a.item then
            a.bodyPart.dressed, a.bodyPart.dressing = true, v:getFullType()
        else
            a.bodyPart.splint, a.bodyPart.factor, a.bodyPart.support = true, 0.5, v:getFullType()
        end
        if not a.keep then v.held = false end
        if a.rippedSheet and not a.keepSheet then a.rippedSheet.held = false end
        return not a.failed
    end
    local function supply(name)
        return { held = true, getFullType = function() return name end }
    end
    local bag = { contains = function(_, v) return v.held end }
    function player:getInventory() return bag end
    function actor:getInventory() return bag end
    local band, splint = { start = stockStart }, { start = stockStart }
    ISApplyBandage, ISSplint = band, splint
    local function begin(class, who, target, limb, use, improvise)
        local a = { character = who, otherPlayer = target, doIt = use, bodyPart = limb,
            complete = stockComplete, stop = stockStop }
        if class == band then a.item = supply("Base.Bandage")
        elseif improvise then a.plank, a.rippedSheet = supply("Base.Plank"), supply("Base.RippedSheets")
        else a.plank = supply("Base.Splint") end
        check(class.start(a) == "started" and a.started, "native start preserved")
        return a
    end
    check(care.install() and care.isInstalled(), "care hooks active")
    local mounted = band.start
    check(mounted ~= stockStart and care.install() and band.start == mounted, "one observer")
    local c = read()
    check(c and c.part == "LowerLeg_R" and c.fractured and c.bandaged == false
        and c.splinted == false and c.bleeding == false and not c.lastAttempt and not c.lastMeal,
        "actual initial state without claims")
    check(not other.people.get(id).care, "no foreign care history")
    local wrong = begin(band, player, actor, actor.left, true)
    local strip = begin(splint, player, actor, part, false)
    local ordinary = begin(splint, player, player, part, true)
    check(wrong.complete == stockComplete and strip.complete == stockComplete and ordinary.complete == stockComplete,
        "unrelated actions untouched")
    local cancelled = begin(splint, player, actor, part, true)
    check(not read().lastAttempt and cancelled:stop() == "stopped" and cancelled.stopped, "cancel reaches stock")
    c = read()
    check(c.lastAttempt and c.lastAttempt.kind == "splint" and c.lastAttempt.state == "cancelled"
        and c.lastAttempt.by == "player" and c.lastAttempt.worldAgeHours == 2 and c.lastAttempt.fullType == "Base.Splint"
        and not c.lastSplint and cancelled.plank.held, "cancelled splint preserves supply")
    local function unproved(x, message)
        x:complete()
        check(x.calls == 1 and not read().lastSplint and read().lastAttempt.state == "cancelled", message)
        part.splint, part.factor, part.support = false, 0, nil
    end
    local x = begin(splint, player, actor, part, true)
    x.skip = true
    unproved(x, "no effect")
    x = begin(splint, player, actor, part, true)
    x.spentOnly = true
    unproved(x, "item use without support")
    x = begin(splint, player, actor, part, true)
    x.keep = true
    unproved(x, "missing item loss")
    x = begin(splint, player, actor, part, true, true)
    x.keepSheet = true
    unproved(x, "sheet must also be spent")
    x = begin(splint, player, actor, part, true)
    x.failed = true
    unproved(x, "engine failure")
    x = begin(splint, player, actor, part, true)
    x.lost = x.plank
    x.plank = supply("Base.Splint")
    unproved(x, "replaced inventory item")
    x = begin(splint, player, actor, part, true)
    x.character = actor
    unproved(x, "changed doctor")
    x = begin(splint, player, actor, part, true)
    x.plank.held = false
    unproved(x, "already missing supply")
    x = begin(splint, player, actor, part, true)
    local key = G.byId(id).key
    G.byId(id).key = "replaced"
    x:complete()
    check(read() == nil, "changed source key")
    G.byId(id).key = key
    check(not read().lastSplint, "no delayed false credit")
    part.splint, part.factor, part.support = false, 0, nil
    x = begin(band, actor, actor, part, true)
    check(x:complete() and not x.item.held and x.calls == 1, "stock dressing completed once")
    c = read()
    check(c.bandaged and c.fractured and c.lastBandage and c.lastBandage.by == "self"
        and c.lastBandage.state == "completed" and c.lastAttempt.kind == "bandage",
        "self care distinguished from a healed fracture")
    x = begin(splint, player, actor, part, true, true)
    check(x:complete() and not x.plank.held and not x.rippedSheet.held, "two real inputs")
    c = read()
    check(c.fractured and c.splinted and c.lastSplint and c.lastSplint.by == "player"
        and c.lastSplint.fullType == "Base.Plank" and c.lastAttempt.kind == "splint"
        and c.lastAttempt.state == "completed" and c.lastBandage.by == "self", "player support")
    part.splint, part.factor, part.support = false, 0, nil
    x = begin(splint, actor, actor, part, true)
    x:SC_onFirstAidCancelled()
    check(read().lastAttempt.state == "cancelled" and read().lastAttempt.by == "self",
        "direct supervised cancellation before queue cleanup")
    x:stop()
    c = read()
    check(not c.splinted and c.lastSplint and c.lastSplint.fullType == "Base.Plank" and c.lastAttempt.by == "self"
        and c.lastAttempt.state == "cancelled", "later interruption keeps success")
    for _, delta in ipairs({ 0, -0.2, math.huge, 0/0 }) do care.meal(actor, "Base.Apple", delta, false) end
    care.meal(actor, "bad", 0.3, false)
    care.meal(player, "Base.Ham", 0.3, false)
    check(not read().lastMeal, "no meal from unusable evidence or another person")
    care.meal(actor, "Base.Apple", 0.15, true)
    c = read()
    check(c.lastMeal and c.lastMeal.fullType == "Base.Apple" and c.lastMeal.hungerRelief == 0.15
        and c.lastMeal.interrupted and c.lastMeal.worldAgeHours == 2, "record a partial bite")
    c.lastMeal.fullType, c.lastAttempt.by, c.lastBandage.by = "Base.Pie", "player", "stranger"
    c = read()
    check(c.lastMeal.fullType == "Base.Apple" and c.lastAttempt.by == "self" and c.lastBandage.by == "self"
        and not c.id and not c.owner and not c.key and not other.people.get(id).care, "detached private copy")
    do
        local helper = { isDead = no, getInventory = actor.getInventory, owned = true }
        local assistant = { id = "sc-assistant", actor = helper, recruited = true }
        local identifier, lookup, live, companion, native = G.idOf, G.byId, G.isActive,
            SC.Actor.isCompanion, SC.Actor.validateNative
        function G.idOf(a) if a == helper then return assistant.id end return identifier(a) end
        function G.byId(key) if key == assistant.id then return assistant end return lookup(key) end
        function G.isActive(a, key) if a == helper then return helper.owned and key == assistant.id end return live(a, key) end
        function SC.Actor.isCompanion(a) return a == helper or companion(a) end
        function SC.Actor.validateNative(a, strict) return a == helper or native(a, strict) end
        x = begin(splint, helper, actor, part, true)
        helper.owned = false
        check(x:complete() and read().lastAttempt.state == "cancelled", "lost helper identity")
        helper.owned, part.splint, part.factor = true, false, 0
        x = begin(splint, helper, actor, part, true)
        check(x:complete() and read().lastSplint.helperId == assistant.id
            and read().lastSplint.by == "companion", "named helper recorded separately from player and self")
        G.idOf, G.byId, G.isActive, SC.Actor.isCompanion, SC.Actor.validateNative =
            identifier, lookup, live, companion, native
    end
    local override = function() return "other" end
    band.start = override
    check(care.remove() and band.start == override and splint.start == stockStart
        and not care.isInstalled(), "remove only our callbacks")
    part.splint, part.factor, part.dressed = false, 0, false
end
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
check(not owner.people.get(id).care, "invalid native ownership hides the chart")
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
check(owner.people.get(id).care.fractured == false, "the live leg confirms the fracture is gone")
check(SC.Rescue.mobility(current) == "independent" and owner.people.get(id).care.lastMeal.interrupted
    and G.byId(id).rescueLeg == nil, "past care persists without a movement lock")
start(nil, "left")
pulse(5)
check(current.left.time == 30 and current.right.writes == 0 and established == "left", "left leg only")
do
    local person = owner.people.get(owner.people.find("partner"))
    check(person and person.injury and person.injury.part == "LowerLeg_L"
        and person.injury.fractureTime == 30 and person.injury.mobility == "down",
        "the owner reads the left lower leg on arrival")
end

-- API 1.1: an ordinary spawn can ask for the same broken leg.
start(nil, false)
local fallen = person(nil, "appear")
fallen.key, fallen.at, fallen.recruited = "fallen", { x = 22, y = 14, z = 0 }, true
fallen.legWound = { leg = "right", kind = "broken" }
local handle, refusal, refusedAt = owner.people.spawn(fallen)
check(handle, "a broken leg at spawn: " .. tostring(refusal) .. " " .. tostring(refusedAt))
pulse(5)
local fallenId = owner.people.find("fallen")
local fallenInfo = fallenId and owner.people.get(fallenId).injury
check(fallenInfo and fallenInfo.part == "LowerLeg_R" and fallenInfo.mobility == "down",
    "the spawned person is down with a broken right leg")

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
check(select(2, S.current()) == "not_offered" and requests == 0, "a bed without a fracture is invalid")
start()
waiting().fracture, waiting().bed = nil, nil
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
