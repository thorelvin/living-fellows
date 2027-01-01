-- SPDX-License-Identifier: MIT
-- Native tickets are local to this process. Only the stable receipt crosses a save.
require "SCSpawnSafety"
local SC = LivingFellows
local People = {}
SC.People = People

local MAX_PENDING, MAX_OWNER_PENDING, MAX_NAMED, MAX_HISTORY = 4, 2, 64, 64
local MAX_SEQUENCE = 10000000
-- A spawn's clear ends within 30 s; the arrival never waits longer than this.
local CLEAR_WAIT_MS = 40000
local states = { pending = true, spawned = true, failed = true }
local fates = { died = true, left = true }
local methods = { appear = true, walk_in = true, radio = true }
local requestFields = { owner = true, how = true, recruited = true, at = true, key = true,
    identity = true, appearance = true, health = true, needs = true, skills = true, kit = true, weapon = true,
    stayGameHours = true, canRecruit = true, greeting = true, refusal = true, relationship = true, clear = true,
    modData = true, legWound = true, limp = true }
local reasons = {
    spawn_invalid = true, spawn_limit_reached = true, companion_limit_reached = true,
    square_unavailable = true, square_unsafe = true, bridge_unavailable = true,
    multiplayer_unsupported = true, spawn_key_taken = true, spawn_interrupted = true,
}

local function empty()
    return { version = 1, revision = 0, serial = 0, requests = {}, named = {} }
end

local ledger = empty()
local active, arrivals, pendingFates = {}, {}, {}
local recovering, settling = false, false
local ownerPresent

local function U() return SC.GameplayUtil end
local function validOwner(owner)
    return owner == "builtin" or type(owner) == "string" and #owner >= 3 and #owner <= 48
        and string.match(owner, "^[a-z0-9.%-]+$") ~= nil
end

local function serial(value, maximum)
    return type(value) == "number" and value >= 0 and value <= maximum and math.floor(value) == value
end

local function validKey(key, owner)
    return type(key) == "string" and SC.StableValue.isAddonKind(key)
        and string.sub(key, 1, #owner + 1) == owner .. ":"
end

local function point(value)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return nil, "at" end
    for key in pairs(value) do
        if key ~= "x" and key ~= "y" and key ~= "z" then
            return nil, type(key) == "string" and "at." .. key or "at"
        end
    end
    for _, key in ipairs({ "x", "y", "z" }) do
        if not SC.StableValue.isFinite(value[key]) or math.abs(value[key]) > 1000000 then
            return nil, "at." .. key
        end
    end
    if math.floor(value.z) ~= value.z then return nil, "at.z" end
    return { x = value.x, y = value.y, z = value.z }
end

local function copy(value)
    return SC.StableValue.copyStrict(value, { maxDepth = 9, maxEntries = 8192, path = "$.people" })
end

local function publish(candidate)
    candidate.revision = ledger.revision + 1
    local persistence = SC.Persistence
    if not persistence or type(persistence.stagePeopleJournal) ~= "function" then return false end
    local called, saved = pcall(persistence.stagePeopleJournal, candidate)
    if not called or saved ~= true then return false end
    ledger = candidate
    return true
end

local function byStoredId(id)
    local vehicle = SC.Vehicle
    if not vehicle or type(vehicle.contains) ~= "function" or not vehicle.contains(id)
        or type(vehicle.exportStored) ~= "function" then return nil end
    return vehicle.exportStored()[id]
end

local function storedOrPending(id)
    return (SC.Vehicle and SC.Vehicle.contains and SC.Vehicle.contains(id))
        or (SC.Persistence and SC.Persistence.isPending and SC.Persistence.isPending(id))
end

local function isLive(record)
    return record and record.actor and not U().isDead(record.actor)
        and SC.Registry.isActive(record.actor, record.id)
end

local function owns(record, request)
    local key = request.key and string.sub(request.key, #request.owner + 2) or nil
    return record and record.id == request.id and record.recruited == request.recruited
        and (record.source or "builtin") == request.owner and record.key == key
end

local function pendingCount(owner)
    local total, own = 0, 0
    for _, request in pairs(ledger.requests) do
        if request.state == "pending" then
            total = total + 1
            if request.owner == owner then own = own + 1 end
        end
    end
    return total, own
end

function People.reservedCount(known)
    local count = 0
    for _, request in pairs(ledger.requests) do
        if request.state == "pending" and not isLive(SC.Registry.byId(request.id))
            and not (SC.Vehicle and SC.Vehicle.contains and SC.Vehicle.contains(request.id)) then
            count = count + 1
            if known then known[request.id] = true end
        end
    end
    return count
end

local function population()
    local known = {}
    local count = #SC.Registry.living() + People.reservedCount(known)
        + (SC.Vehicle and SC.Vehicle.storedCount and SC.Vehicle.storedCount() or 0)
        + (SC.Spawn and SC.Spawn.pendingReservationCount and SC.Spawn.pendingReservationCount() or 0)
    local persistence = SC.Persistence
    local waiting = persistence and persistence.pendingSnapshot and persistence.pendingSnapshot() or {}
    for id, entry in pairs(waiting) do
        if not known[id] and (entry.status ~= "quarantined" or entry.hasSpawnTicket)
            and not isLive(SC.Registry.byId(id))
            and not (SC.Vehicle and SC.Vehicle.contains and SC.Vehicle.contains(id)) then
            count = count + 1
        end
    end
    return count
end

function People.hasRoom(owner)
    local total, own = pendingCount(owner)
    if total >= MAX_PENDING or (owner ~= "builtin" and own >= MAX_OWNER_PENDING) then
        return false, "spawn_limit_reached"
    end
    if population() >= U().config("maxCompanions") then return false, "companion_limit_reached" end
    return true
end

local function pendingStrangers()
    local count = 0
    for _, request in pairs(ledger.requests) do
        if request.state == "pending" and request.owner ~= "builtin" and request.recruited == false
            and SC.Registry.byId(request.id) == nil then
            count = count + 1
        end
    end
    return count
end

local function idInUse(id)
    if SC.Registry.byId(id) or storedOrPending(id) then return true end
    for _, row in pairs(ledger.requests) do
        if row.id == id and row.state ~= "failed" then return true end
    end
    for _, row in pairs(ledger.named) do
        if row.id == id then return true end
    end
    return false
end

local function keyTaken(key)
    local row = key and ledger.named[key]
    return row ~= nil and not row.fate
end

local function stage(owner, recruited, how, at, key, existingId, public, guarded)
    local room, refusal = People.hasRoom(owner)
    if not room then return nil, refusal end
    if key then
        if keyTaken(key) then return nil, "spawn_key_taken" end
        local row = ledger.named[key]
        local count = 0
        for savedKey in pairs(ledger.named) do
            if validKey(savedKey, owner) then count = count + 1 end
        end
        if not row and count >= MAX_NAMED then return nil, "spawn_limit_reached" end
    end

    local candidate = copy(ledger)
    if not candidate then return nil, "spawn_limit_reached" end
    local id = existingId
    repeat
        candidate.serial = candidate.serial + 1
        if candidate.serial > MAX_SEQUENCE then return nil, "spawn_limit_reached" end
        if not existingId then id = "sc-people-" .. tostring(candidate.serial) end
    until existingId or not idInUse(id)
    if existingId and idInUse(id) then return nil, "spawn_key_taken" end
    local handle = candidate.serial
    candidate.requests[handle] = {
        id = id, owner = owner, recruited = recruited, how = how, state = "pending", at = at, key = key,
        previousNamed = key and candidate.named[key] or nil,
        public = public == true or nil, guarded = guarded == true or nil,
    }
    if key then candidate.named[key] = { id = id, request = handle } end
    if not publish(candidate) then return nil, "spawn_interrupted" end
    return handle, id
end

local function trimHistory(candidate)
    local terminal = {}
    for handle, row in pairs(candidate.requests) do
        if row.state ~= "pending" then terminal[#terminal + 1] = handle end
    end
    if #terminal <= MAX_HISTORY then return end
    table.sort(terminal, function(left, right)
        local a = candidate.requests[left].settled or left
        local b = candidate.requests[right].settled or right
        return a < b or a == b and left < right
    end)
    for index = 1, #terminal - MAX_HISTORY do candidate.requests[terminal[index]] = nil end
end

local function publishSpawnFinished(handle, request)
    local lifecycle = SC.Lifecycle
    if request.public == true and lifecycle and lifecycle.has("spawn.finished") then
        lifecycle.notify("spawn.finished", {
            request = handle, key = request.key and request.key:sub(#request.owner + 2), source = request.owner,
            how = request.how, recruited = request.recruited, outcome = request.state,
            id = request.state == "spawned" and request.id or nil, reason = request.reason,
        })
    end
end

local function settle(handle, outcome, reason, deferEvent)
    local candidate = copy(ledger)
    if not candidate then return false end
    local request = candidate.requests[handle]
    if not request or request.state ~= "pending" then return false end
    request.state, request.reason, request.settled = outcome, reason, ledger.revision + 1
    if outcome == "failed" and request.key then
        local row = candidate.named[request.key]
        if row and row.request == handle then candidate.named[request.key] = request.previousNamed end
    end
    request.previousNamed = nil
    trimHistory(candidate)
    if not publish(candidate) then return false end
    local strangers = SC.PeopleStrangers
    if outcome == "failed" and request.guarded and strangers then
        strangers.clearCurrentRecruitment(request.id)
    end
    if not deferEvent then publishSpawnFinished(handle, request) end
    return request
end

function People.isSpawnFailure(reason)
    return reasons[reason] == true
end

local function primary()
    return type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
end

local function welcomeSquare(square)
    if not square then return false end
    return U().call(square, "isFree", false) == true
        and U().call(square, "TreatAsSolidFloor") == true
        and U().call(square, "isSafeToSpawn") == true
        and not U().call(square, "getVehicleContainer")
end

local function arrivalOrigin(square)
    return U().isSafeSpawnSquare(square) and not U().call(square, "getVehicleContainer")
end

local function unseen(square, player)
    local index = U().call(player, "getPlayerNum")
    if type(index) ~= "number" then return false end
    local seen, read = U().call(square, "isCanSee", index)
    return read and seen == false
end

-- The spot must be on the player's floor, within 30 m.
local function within(at, player)
    if not player then return false, "square_unavailable" end
    local x, y, z = U().position(player)
    if x == nil or y == nil or not at.inRoom and z ~= at.z or (x - at.x)^2 + (y - at.y)^2 > 900 then
        return false, "square_unavailable"
    end
    return true
end

-- The game creates a person only on an empty square. Someone still on their
-- way in doesn't stand there yet, so their square is taken too.
local function awaited(square)
    for _, session in pairs(active) do
        if session.square == square then return true end
    end
    return false
end

local function locate(at, player)
    local reachable, unavailable = within(at, player)
    if not reachable then return nil, unavailable end
    local target = U().gridSquare(math.floor(at.x), math.floor(at.y), at.z)
    if not target then return nil, "square_unavailable" end
    if arrivalOrigin(target) and not awaited(target) and SC.SpawnSafety.checkArrival(target)
        and (not at.inRoom or SC.PlaceBuildings.hidden(player, target)) then
        return target, nil, { x = at.x, y = at.y, z = at.z }
    end
    return nil, "square_unsafe"
end

-- A walk-in needs a hidden square with a way to the player. One search over
-- blocked ground costs most of a second and up to four are needed, so a long
-- one goes on over the next frames instead of holding up the game.
local SEARCH_NOW_MS, SEARCH_SLICE_MS = 8, 4
local SEARCH_NODES, SEARCH_TRIES = 192, 4
local SEARCH_RADII = { 14, 22, 30 }

-- The scheduler asks whether its task is on only at startup.
local function wakeSearch(on)
    if SC.Scheduler and SC.Scheduler.setEnabled then SC.Scheduler.setEnabled("people-search", on) end
end

local function beginWalk(at, player)
    local reachable, unavailable = within(at, player)
    if not reachable then return nil, unavailable end
    local target = U().gridSquare(math.floor(at.x), math.floor(at.y), at.z)
    if not target or not SC.Navigation or not SC.Navigation.beginBoundedPathSearch then
        return nil, "square_unavailable"
    end
    if not welcomeSquare(target) then
        for _, offset in ipairs({ {1, 0}, {-1, 0}, {0, 1}, {0, -1} }) do
            local nearby = U().gridSquare(math.floor(at.x) + offset[1],
                math.floor(at.y) + offset[2], at.z)
            if welcomeSquare(nearby) then target = nearby; break end
        end
    end
    if not welcomeSquare(target) or not SC.SpawnSafety.checkArrival(target) then return nil, "square_unsafe" end
    local tx, ty, tz = U().position(target)
    return { at = at, target = target, welcome = { x = tx, y = ty, z = tz }, next = 0, tries = 0 }
end

-- The next hidden, safe square to try, out from the spot.
local function nextStart(search, player)
    local at = search.at
    while search.next < #SEARCH_RADII * 8 and search.tries < SEARCH_TRIES do
        local radius = SEARCH_RADII[math.floor(search.next / 8) + 1]
        local angle = (search.next % 8) * math.pi / 4
        search.next = search.next + 1
        local square = U().gridSquare(math.floor(at.x + math.cos(angle) * radius),
            math.floor(at.y + math.sin(angle) * radius), at.z)
        if arrivalOrigin(square) and not awaited(square) and unseen(square, player) then
            search.tries = search.tries + 1
            if SC.SpawnSafety.checkArrival(square) then return square end
        end
    end
end

-- "found" with the square, "none", or "pending" once the time is used up.
local function stepWalk(search, player, budgetMs)
    local clock = type(getTimestampMs) == "function" and getTimestampMs or nil
    local started = clock and clock()
    local function left() return clock and budgetMs - math.max(0, clock() - started) or budgetMs end
    while true do
        if not search.job then
            search.square = nextStart(search, player)
            if not search.square then return "none" end
            search.options = { nodeBudget = SEARCH_NODES, reachabilityOnly = true }
            search.job = SC.Navigation.beginBoundedPathSearch(search.square, search.target, search.options)
        end
        search.options.sliceBudgetMs = math.max(1, left())
        local status, path = SC.Navigation.resumeBoundedPathSearch(search.job, SEARCH_NODES)
        if status ~= "pending" then
            search.job = nil
            if type(path) == "table" and #path > 1 then return "found", search.square end
        end
        if left() <= 0 then return "pending" end
    end
end

local function dispatch(handle, square, profile, onFinish)
    local session = { onFinish = onFinish, busy = true, square = square }
    active[handle] = session
    local called, ticket, reason = pcall(SC.Actor.beginSpawn, square, profile)
    session.busy = false
    if not called then
        -- No ticket is available to cancel. Keep the exact reservation until
        -- a committed actor can settle it or cold restore confirms absence.
        session.uncertain = true
        return false, "spawn_interrupted"
    end
    if ticket then
        session.ticket = ticket
        return true
    end
    local request = ledger.requests[handle]
    session.failed = true
    session.reason = request and request.public and reasons[reason] and reason or "spawn_interrupted"
    if settle(handle, "failed", session.reason) then active[handle] = nil end
    return false, reason or session.reason
end

-- A starting injury is applied once to this new, still-hidden companion.
-- Saved companions come back through the ordinary vitals transaction.
local function initialFracture(actor, entry, id, spec, square)
    if entry.id ~= id or entry.actor ~= actor or entry.recruited ~= true or entry.rescueLeg ~= nil
        or entry.source ~= spec.owner or entry.key ~= spec.key or entry.order ~= "stay"
        or SC.Registry.byId(id) ~= entry or not SC.Registry.isActive(actor, id)
        or not SC.Actor.isCompanion(actor) or not SC.Actor.validateNative(actor, true)
        or actor:getCurrentSquare() ~= square or actor:isDead() or actor:getVehicle()
        or not ownerPresent or ownerPresent(spec.owner) ~= true
        or People.find(spec.owner, spec.key) ~= id then return false end
    local right = spec.fracture == "right"
    local part = actor:getBodyDamage():getBodyPart(right and BodyPartType.LowerLeg_R or BodyPartType.LowerLeg_L)
    if not part or tostring(part:getType()) ~= (right and "LowerLeg_R" or "LowerLeg_L") then return false end
    local prior = part:getFractureTime()
    if not SC.StableValue.isFinite(prior) or prior > 0 or part:isSplint() ~= false then return false end
    part:setFractureTime(30)
    return part:getFractureTime() == 30 and SC.Rescue.mark(actor, spec.fracture) == true
        and entry.rescueLeg == spec.fracture
end

-- The second half of an arrival: the native profile, its last checks, and the
-- bridge. Returns started, failure, setup path, and whether setup failed.
local function launch(handle, id, spec, square)
    local built, profile, setupFailure, setupPath = pcall(SC.PeopleSetup.profile, id,
        spec.recruited, spec.owner, spec.key, spec.setup)
    if not built or type(profile) ~= "table" then
        local refused = reasons[setupFailure] and setupFailure or "spawn_invalid"
        if not settle(handle, "failed", refused) then
            active[handle] = { failed = true, reason = refused }
        end
        return false, refused, setupPath, true
    end
    local initialize, how, options, strangers = profile.initialize, spec.how, spec.options, spec.strangers
    -- SCActor wraps initialization failures in a diagnostic and can defer
    -- the terminal poll until cleanup finishes. Keep our own refusal on this
    -- request, without interpreting the provider's diagnostic as an API reason.
    local function refuse(reason)
        active[handle].reason = reason
        return false, reason
    end
    profile.initialize = function(actor, input)
        if population() > U().config("maxCompanions") then return refuse("companion_limit_reached") end
        if not SC.SpawnSafety.checkArrival(square) or (how == "walk_in" and not unseen(square, primary()))
            or (spec.at.inRoom and not SC.PlaceBuildings.hidden(primary(), square)) then
            return refuse("square_unsafe")
        end
        if initialize then
            local applied, why = initialize(actor, input)
            if applied ~= true then return false, why end
        end
        if spec.body and not SC.AddonBody.arrive(actor, input, spec.body) then return refuse("spawn_interrupted") end
        if strangers then return strangers.initialize(input, options) end
        return true
    end
    if spec.fracture then
        profile.state = profile.state or {}
        profile.state.order = { current = "stay", anchor = {
            x = square:getX(), y = square:getY(), z = square:getZ() } }
        profile.afterRegister = function(actor, entry)
            local called, applied = pcall(initialFracture, actor, entry, id, spec, square)
            if not called or not applied then return refuse("spawn_invalid") end
            if spec.bed then SC.Rescue.tryBed(entry, spec.bed) end
            if SC.Dialogue and SC.Dialogue.reserveOpening then SC.Dialogue.reserveOpening(actor) end
            return true
        end
    end
    local onFinish = spec.onFinish
    local function completed(result)
        if result.id and strangers then strangers.activated(SC.Registry.byId(result.id), options) end
        if onFinish then onFinish(result) end
    end
    return dispatch(handle, square, profile, completed)
end

local function abandon(handle, session, reason)
    active[handle] = { failed = true, reason = reason, onFinish = session.spec.onFinish }
end

-- The session's slot is overwritten, never emptied and refilled, because the
-- pulse is walking the table.
local function arrive(handle, request, session, square, welcome)
    if welcome and (welcome.x ~= request.at.x or welcome.y ~= request.at.y or welcome.z ~= request.at.z) then
        local candidate = copy(ledger)
        local row = candidate and candidate.requests[handle]
        if row then
            row.at = welcome
            if not publish(candidate) then return abandon(handle, session, "spawn_interrupted") end
        end
    end
    launch(handle, request.id, session.spec, square)
    if active[handle] == session then active[handle] = nil end
end

local function searchOn(handle, request, session, budgetMs)
    local search = session.searching
    local state, square = stepWalk(search, primary(), budgetMs)
    session.square = search.square
    if state == "none" then return abandon(handle, session, "square_unsafe") end
    if state == "found" then
        session.square, session.searching = nil, nil
        arrive(handle, request, session, square, search.welcome)
    elseif state == "pending" then
        wakeSearch(true)
    end
end

-- After a spawn's clear: the square is chosen now, against the cleared ground.
local function arriveAfterClear(handle, request, session)
    local spec = session.spec
    if spec.how == "walk_in" then
        local search, unavailable = beginWalk(spec.at, primary())
        if not search then return abandon(handle, session, unavailable) end
        session.searching = search
        return searchOn(handle, request, session, SEARCH_NOW_MS)
    end
    local square, unavailable, welcome = locate(spec.at, primary())
    if not square then return abandon(handle, session, unavailable) end
    arrive(handle, request, session, square, welcome)
end

-- True while someone's way in is still being looked for.
function People.searching()
    for _, session in pairs(active) do
        if session.searching then return true end
    end
    return false
end

-- One short slice of the first open search.
function People.searchPulse()
    if settling then return end
    for handle, session in pairs(active) do
        local request = ledger.requests[handle]
        if request and session.searching and not session.busy then
            searchOn(handle, request, session, SEARCH_SLICE_MS)
            break
        end
    end
    if not People.searching() then wakeSearch(false) end
end

function People.beginRadio(id, square, at, profile, onFinish)
    if not SC.Registry.isValidId(id) then return nil, "spawn_invalid" end
    local coordinate = point(at)
    if not coordinate then return nil, "square_unavailable" end
    local handle, second = stage("builtin", true, "radio", coordinate, nil, id)
    if not handle then return nil, second end
    local started, reason = dispatch(handle, square, profile, onFinish)
    if started then return handle end
    return nil, reason
end

function People.pendingRadio(id)
    for _, request in pairs(ledger.requests) do
        if request.state == "pending" and request.how == "radio" and request.id == id then return true end
    end
    return false
end

local function multiplayer()
    return (type(isClient) == "function" and isClient())
        or (type(isServer) == "function" and isServer())
end

function People.spawn(request, onFinish, public, noteOwner, fracture, storyStart, bed)
    if multiplayer() then return nil, "multiplayer_unsupported" end
    if type(request) ~= "table" or getmetatable(request) ~= nil then
        return nil, "spawn_invalid", public and "request" or nil
    end
    if not validOwner(request.owner) or public and request.owner == "builtin" then
        return nil, "spawn_invalid", public and "owner" or nil
    end
    if request.how ~= "appear" and request.how ~= "walk_in" then
        return nil, "spawn_invalid", public and "how" or nil
    end
    if type(request.recruited) ~= "boolean" then
        return nil, "spawn_invalid", public and "recruited" or nil
    end
    for field in pairs(request) do
        if not requestFields[field] then
            return nil, "spawn_invalid", type(field) == "string" and field or "request"
        end
    end
    local persistence = SC.Persistence
    if persistence and persistence.restoreStatus and persistence.restoreStatus() ~= true then
        return nil, "spawn_interrupted"
    end
    local at, atPath
    local roomArrival = noteOwner and type(request.at) == "table" and rawget(request.at, "place") ~= nil
    if roomArrival then
        if request.how ~= "appear" then return nil, "spawn_invalid", "at" end
        local player = primary()
        local refused
        at, refused = SC.PlaceBuildings.spawnPoint(request.at, player, function(square, spot)
            spot.inRoom = true
            return within(spot, player) and not awaited(square) and arrivalOrigin(square)
                and SC.SpawnSafety.checkArrival(square)
        end)
        if not at then return nil, refused, "at" end
    else
        at, atPath = point(request.at)
    end
    if not at then return nil, "spawn_invalid", public and atPath or "at" end
    local key
    if request.key ~= nil then
        if request.owner == "builtin" or not SC.StableValue.isAddonName(request.key) then
            return nil, "spawn_invalid", "key"
        end
        if public and SC.Scenarios and SC.Scenarios.reservesPerson
            and SC.Scenarios.reservesPerson(request.owner, request.key) then
            return nil, "spawn_key_taken", "key"
        end
        key = request.owner .. ":" .. request.key
    end
    if not SC.Actor or not SC.Actor.checkBridge or SC.Actor.checkBridge(false) ~= true then
        return nil, "bridge_unavailable"
    end
    local strangers, options = SC.PeopleStrangers, nil
    if strangers then
        local field
        options, field = strangers.validate(request)
        if not options then return nil, "spawn_invalid", field end
        if type(options) == "table" and not strangers.canAdmit(pendingStrangers()) then
            return nil, "spawn_limit_reached"
        end
    end
    -- Only SCScenarios supplies this internal argument. A public request asks
    -- for a broken leg with legWound instead, checked by SCAddonBody below.
    if fracture ~= nil and (public or noteOwner ~= request.owner or not key or not request.recruited
        or request.how ~= "appear" or (fracture ~= "left" and fracture ~= "right")) then
        return nil, "spawn_invalid", "fracture"
    end
    -- Only a starting companion can inherit a family bond. The request
    -- table never supplies this flag, even for an add-on's own recruit.
    local starting = storyStart == true and not public and request.recruited and key ~= nil
        and noteOwner == request.owner
    local setup, reason, path = SC.PeopleSetup.validate(request, noteOwner, starting)
    if not setup then return nil, reason, path end
    local body = false
    if SC.AddonBody then
        body, path = SC.AddonBody.validate(request)
        if body == nil then return nil, "spawn_invalid", path end
        if body and body.legWound and body.legWound.kind == "broken" then fracture = body.legWound.leg end
    end
    local clear = request.clear
    if clear ~= nil and not (SC.PlaceClearing and SC.PlaceClearing.validRadius(clear)) then
        return nil, "spawn_invalid", "clear"
    end
    local player = primary()
    local guarded = public == true and not request.recruited and type(options) == "table" and options.canRecruit ~= nil
    local spec = { owner = request.owner, how = request.how, recruited = request.recruited, key = request.key,
        at = at, setup = setup, options = options, strangers = strangers, onFinish = onFinish, fracture = fracture,
        body = body,
        bed = starting and fracture and bed or nil }
    if clear ~= nil then
        -- Best effort: the arrival waits for the clear, then the usual checks decide.
        local reachable, unavailable = within(at, player)
        if not reachable then return nil, unavailable, public and "at" or nil end
        local coordinate = { x = at.x, y = at.y, z = at.z }
        local handle, id = stage(request.owner, request.recruited, request.how, coordinate, key, nil, public, guarded)
        if not handle then return nil, id, public and id == "spawn_key_taken" and "key" or nil end
        local job = SC.PlaceClearing.begin({ x = math.floor(at.x), y = math.floor(at.y), z = at.z, radius = clear },
            player)
        active[handle] = { clearing = job or false, spec = spec, since = U().nowMs() }
        return handle
    end
    -- Before the square: the person who has this key may be the one standing there.
    if keyTaken(key) then return nil, "spawn_key_taken", public and "key" or nil end
    local square, unavailable, welcome, search, state
    if request.how == "walk_in" then
        search, unavailable = beginWalk(at, player)
        if search then
            state, square = stepWalk(search, player, SEARCH_NOW_MS)
            welcome, unavailable = search.welcome, "square_unsafe"
        end
    else
        square, unavailable, welcome = locate(at, player)
    end
    if not square and state ~= "pending" then return nil, unavailable, public and "at" or nil end
    local handle, id = stage(request.owner, request.recruited, request.how, welcome, key, nil, public, guarded)
    if not handle then return nil, id, public and id == "spawn_key_taken" and "key" or nil end
    if state == "pending" then
        active[handle] = { searching = search, spec = spec, square = search.square }
        wakeSearch(true)
        return handle
    end
    local started, failure, setupPath, setupFailed = launch(handle, id, spec, square)
    if setupFailed then
        if public then return handle end
        return nil, failure, setupPath
    end
    if not started and not public then return nil, reasons[failure] and failure or "spawn_interrupted" end
    return handle
end

function People.spawnStatus(handle, owner)
    local row = serial(handle, MAX_SEQUENCE) and handle > 0 and ledger.requests[handle] or nil
    if owner ~= nil then
        if not row or row.owner ~= owner or row.public ~= true then
            return "failed", "spawn_not_found"
        end
    elseif not row then
        return nil, "spawn_interrupted"
    end
    if row.state == "spawned" then return row.state, row.id end
    return row.state, row.reason
end

function People.find(owner, key)
    if not validOwner(owner) or not SC.StableValue.isAddonName(key) then return nil end
    local row = ledger.named[owner .. ":" .. key]
    if not row then return nil end
    if row.fate then return nil, row.fate end
    return row.id
end

function People.recruitmentCandidate(owner, key)
    if not validOwner(owner) or owner == "builtin" or not SC.StableValue.isAddonName(key) then return nil end
    local full = owner .. ":" .. key
    local named = ledger.named[full]
    if not named or named.fate then return nil end
    local record = SC.Registry.byId(named.id)
    local pending = SC.Persistence and SC.Persistence.pendingPeopleRecord
    if not record and pending then record = pending(named.id) end
    if record then
        local strangers = SC.PeopleStrangers
        if strangers and strangers.is(record) and record.personRecruitGuarded == true
            and not (record.runtime and record.runtime.removalPending)
            and not (record.actor and U().isDead(record.actor))
            and record.id == named.id and record.source == owner and record.key == key then
            return named.id
        end
        return nil
    end
    local request = ledger.requests[named.request]
    if request and request.state == "pending" and request.public and request.guarded
        and request.id == named.id and request.owner == owner and request.key == full then
        return named.id
    end
end

local function applyFate(key, id, fate)
    local row = ledger.named[key]
    if not row or row.id ~= id or row.fate then return true end
    local candidate = copy(ledger)
    if not candidate then return false end
    candidate.named[key].fate = fate
    return publish(candidate)
end

function People.namedPersonFinished(record)
    local row = record.source and record.key and ledger.named[record.source .. ":" .. record.key]
    return row ~= nil and (row.id ~= record.id or row.fate ~= nil)
end

function People.personFate(record)
    local row = record.source and record.key and ledger.named[record.source .. ":" .. record.key]
    if row and row.id == record.id then return row.fate end
end

function People.markFate(record, fate)
    if not record or not fates[fate] then return false end
    arrivals[record.id] = nil
    local key = record.source and record.key and record.source .. ":" .. record.key
    local saved = key and ledger.named[key]
    if not saved or saved.id ~= record.id or saved.fate then return false end
    if applyFate(key, record.id, fate) then return true end
    pendingFates[key] = { id = record.id, fate = fate }
    return false
end

function People.cancelNeutralArrival(id)
    if id then arrivals[id] = nil end
end

function People.walkNeutral(actor, snapshot)
    local utility, id = U(), SC.Registry.idOf(actor)
    local arrival = id and arrivals[id]
    if not arrival or (snapshot and ((snapshot.threatCount or 0) > 0
        or snapshot.humanThreat ~= nil)) then return nil end
    if utility.nowMs() >= arrival.expires then
        arrivals[id] = nil
        return nil
    end
    local at = arrival.at
    local square = utility.gridSquare(at.x, at.y, at.z)
    if not square or not SC.Navigation or not SC.Navigation.request then return nil end
    if utility.sameSquare(utility.squareOf(actor), square) then
        arrivals[id] = nil
        utility.stop(actor)
        return true, "person_arrived"
    end
    local okay, status = SC.Navigation.request(actor, square, "walk", {
        action = "walk_to_square", snapshot = snapshot, orderedFloor = at.z,
    })
    return okay == true, status or "person_walking_in"
end

-- An add-on's stranger told to stay, as after an escort, holds that spot:
-- back to it after taking cover, and still while there.
function People.holdNeutral(actor, commands, snapshot)
    local utility, id = U(), SC.Registry.idOf(actor)
    local record = id and SC.Registry.byId(id)
    local strangers = SC.PeopleStrangers
    if not record or record.actor ~= actor or not strangers or not strangers.is(record) then return nil end
    local anchor = record.personPost or (type(commands) == "table" and commands.order == "stay" and commands.anchor)
    if type(anchor) ~= "table" then return nil end
    if snapshot and ((snapshot.threatCount or 0) > 0 or snapshot.humanThreat ~= nil) then return nil end
    local x, y, z = tonumber(anchor.x), tonumber(anchor.y), tonumber(anchor.z) or 0
    local square = x and y and utility.gridSquare(math.floor(x), math.floor(y), math.floor(z))
    if not square then
        if record.personPost then return true, "person_holding" end
        return nil
    end
    if utility.sameSquare(utility.squareOf(actor), square) then
        utility.stop(actor)
        return true, "person_holding"
    end
    if not SC.Navigation or not SC.Navigation.request then return nil end
    local okay, status = SC.Navigation.request(actor, square, "walk", {
        action = "walk_to_square", snapshot = snapshot, orderedFloor = math.floor(z),
        requireSameSquare = record.personPost ~= nil or nil,
    })
    return okay == true, status or "person_returning"
end

local function settlePerson(request, record)
    if request.recruited then
        if SC.BaseLife and SC.BaseLife.active() then
            local background = record.state and record.state.personality and record.state.personality.background
            local role = SC.Background and SC.Background.preferredRole(background) or "generalist"
            SC.BaseLife.assign(record.id, role, false)
        end
        if SC.Guidance and SC.Guidance.report then
            SC.Guidance.report("recruited", { actor = record.actor, player = primary() })
        end
        if SC.Lifecycle then SC.Lifecycle.publishRecruitment(record.id, nil, record.source, record.key) end
    end
    if request.how == "walk_in" then
        if request.recruited then
            SC.Commands.issue(record.id, "move_to", request.at, primary())
        else
            arrivals[record.id] = { at = request.at, expires = U().nowMs() + 90000 }
        end
    end
end

local function finishPerson(handle, session, request, record, success, reason)
    if success then settlePerson(request, record) end
    if session.onFinish then
        if success then
            session.onFinish({ request = handle, key = record.key, id = request.id,
                source = request.owner, how = request.how, recruited = request.recruited })
        else
            session.onFinish({ request = handle, reason = reason })
        end
    end
end

local function finish(handle, session, request)
    local record = SC.Registry.byId(request.id)
    local success = session.actor ~= nil and owns(record, request) and record.actor == session.actor and isLive(record)
    local reason = not success and (session.reason or "spawn_interrupted") or nil
    local completed = settle(handle, success and "spawned" or "failed", reason, true)
    if not completed then return end
    active[handle] = nil
    if request.how == "radio" then
        if session.onFinish then session.onFinish(success, session.actor) end
    elseif completed.public then
        -- The public event follows recruitment and neutral activation. The
        -- durable result still needs reporting if a post-commit effect throws.
        local okay, failure = pcall(finishPerson, handle, session, request, record, success, reason)
        publishSpawnFinished(handle, completed)
        if not okay then error(failure, 0) end
    else
        finishPerson(handle, session, request, record, success, reason)
    end
end

function People.bindOwnerCheck(check)
    ownerPresent = check
end

local function savedActorOwns(request)
    local persistence = SC.Persistence
    local saved = persistence.pendingPeopleRecord and persistence.pendingPeopleRecord(request.id)
    return owns(saved, request)
end

local function reconcile()
    if not recovering or not SC.Persistence or SC.Persistence.restoreStatus() ~= true then return end
    recovering = false
    for handle, request in pairs(ledger.requests) do
        if request.state == "pending" and not active[handle] then
            local record = SC.Registry.byId(request.id)
            local stored = byStoredId(request.id)
            local orphan = request.owner ~= "builtin" and ownerPresent and ownerPresent(request.owner) == false
            -- An exact saved actor is already a person even when their
            -- arrival receipt was still pending at the save boundary.
            if owns(record, request) and isLive(record) or owns(stored, request)
                or orphan and savedActorOwns(request) then
                if not settle(handle, "spawned") then recovering = true end
            elseif not orphan and storedOrPending(request.id) and not stored then
                recovering = true
            elseif settle(handle, "failed", "spawn_interrupted") then
                print("[LivingFellows][people] unresolved arrival " .. request.id .. " spawn_interrupted")
            else
                recovering = true
            end
        end
    end
end

function People.pulse(radio)
    if settling then return end
    if not radio then
        reconcile()
        for key, row in pairs(pendingFates) do
            if applyFate(key, row.id, row.fate) then pendingFates[key] = nil end
        end
    end
    for handle, session in pairs(active) do
        local request = ledger.requests[handle]
        if request and not session.busy and (request.how == "radio") == (radio == true) then
            if session.spec then
                if session.searching then
                    -- People.searchPulse has it.
                elseif not session.clearing or SC.PlaceClearing.finished(session.clearing)
                    or U().nowMs() - session.since > CLEAR_WAIT_MS then
                    arriveAfterClear(handle, request, session)
                end
            elseif session.ticket then
                session.busy = true
                local called, actor, reason = pcall(SC.Actor.pollSpawn, session.ticket)
                session.busy = false
                if called and reason ~= "spawn_pending" then
                    session.ticket, session.actor = nil, actor
                    session.failed = actor == nil
                    session.reason = session.reason or (reasons[reason] and reason or nil)
                end
            elseif session.uncertain then
                local record = SC.Registry.byId(request.id)
                if owns(record, request) and isLive(record) then
                    session.uncertain, session.actor = nil, record.actor
                end
            end
            if session.actor or session.failed then
                settling = true
                local okay, failure = pcall(finish, handle, session, request)
                settling = false
                if not okay then error(failure, 0) end
            end
        end
    end
end

local function accepted(source)
    if source == nil then return empty() end
    local value = copy(source)
    if not value or value.version ~= 1 or not serial(value.revision, MAX_SEQUENCE * 4)
        or not serial(value.serial, MAX_SEQUENCE)
        or type(value.requests) ~= "table" or type(value.named) ~= "table" then return nil end
    local pending, terminal, ids, ownerPending, ownerKeys = 0, 0, {}, {}, {}
    for handle, row in pairs(value.requests) do
        if not serial(handle, value.serial) or handle == 0 or type(row) ~= "table"
            or not SC.Registry.isValidId(row.id) or not validOwner(row.owner)
            or not states[row.state] or not methods[row.how] or type(row.recruited) ~= "boolean"
            or not point(row.at) or (row.key ~= nil and not validKey(row.key, row.owner))
            or (row.reason ~= nil and not reasons[row.reason])
            or (row.public ~= nil and (row.public ~= true or row.owner == "builtin" or row.how == "radio"))
            or (row.guarded ~= nil and (row.guarded ~= true or row.public ~= true or row.recruited))
            or (row.settled ~= nil and (row.state == "pending" or not serial(row.settled, value.revision)
                or row.settled == 0))
            or (row.how == "radio" and row.owner ~= "builtin") then return nil end
        local previous = row.previousNamed
        if previous ~= nil and (row.state ~= "pending" or not row.key or type(previous) ~= "table"
            or not SC.Registry.isValidId(previous.id) or not serial(previous.request, handle - 1)
            or previous.request == 0 or not fates[previous.fate]) then return nil end
        if row.state == "pending" then
            if ids[row.id] then return nil end
            ids[row.id] = true
            pending = pending + 1
            ownerPending[row.owner] = (ownerPending[row.owner] or 0) + 1
            if row.owner ~= "builtin" and ownerPending[row.owner] > MAX_OWNER_PENDING then return nil end
            if row.key then
                local key = value.named[row.key]
                if type(key) ~= "table" or key.id ~= row.id or key.request ~= handle or key.fate then return nil end
            end
        else
            terminal = terminal + 1
        end
    end
    if pending > MAX_PENDING or terminal > MAX_HISTORY then return nil end
    for key, row in pairs(value.named) do
        if not SC.StableValue.isAddonKind(key) or type(row) ~= "table"
            or not SC.Registry.isValidId(row.id) or not serial(row.request, value.serial)
            or row.request == 0 or (row.fate ~= nil and not fates[row.fate]) then return nil end
        local owner = string.match(key, "^([^:]+):")
        ownerKeys[owner] = (ownerKeys[owner] or 0) + 1
        if ownerKeys[owner] > MAX_NAMED then return nil end
    end
    return value
end

function People.export()
    if ledger.serial == 0 then return nil end
    return copy(ledger)
end

function People.restore(source)
    for _ in pairs(active) do return false, "people_tickets_pending" end
    local value = accepted(source)
    if not value then return false, "invalid people ledger" end
    local persistence = SC.Persistence
    local raw = persistence and persistence.readPeopleJournal and persistence.readPeopleJournal()
    local newer = accepted(raw)
    if newer and newer.revision > value.revision then value = newer end
    ledger, arrivals, pendingFates, recovering = value, {}, {}, true
    return true
end

function People.prepareReset()
    for handle, session in pairs(active) do
        if session.ticket then
            local called, cancelled, reason = pcall(SC.Actor.cancelSpawn, session.ticket)
            if not called or cancelled ~= true then return false, tostring(reason or cancelled) end
            session.ticket, session.failed, session.reason = nil, true, "spawn_interrupted"
        end
    end
    return true
end

function People.reset()
    if SC.PeopleStrangers then SC.PeopleStrangers.reset() end
    ledger, active, arrivals, pendingFates, recovering, settling = empty(), {}, {}, {}, false, false
    return true
end

if SC.Spawn and SC.Spawn.bindReservationCount then
    SC.Spawn.bindReservationCount(People.reservedCount)
end
SC.SaveSections.publish("People", People)
return People
