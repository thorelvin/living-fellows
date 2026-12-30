-- SPDX-License-Identifier: MIT
-- Exercise the production save, actor initialization and registry commit. Mock
-- the native body, inventory and floor occupancy at the spawn boundary.
local SC = LivingFellows
local P, R, G = SC.Persistence, SC.Rescue, SC.Registry
local id, checks = "sc-rescue-patient", 0
local function check(value, message)
    checks = checks + 1
    assert(value, "rescue persistence " .. checks .. ": " .. tostring(message))
end
local function nothing() end
local function list(rows)
    return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end }
end
BodyPartType = { LowerLeg_L = "LowerLeg_L", LowerLeg_R = "LowerLeg_R" }
local function leg(name)
    local part = { time = 0 }
    function part:getType() return name end
    function part:getFractureTime() return self.time end
    function part:setFractureTime(value) self.time = value end
    function part:isSplint() return self.splint == true end
    function part:getSplintItem() return self.item end
    function part:setSplintItem(value) self.item = value end
    function part:getSplintFactor() return self.factor or 0 end
    function part:setSplint(flag, factor) self.splint, self.factor = flag, factor end
    -- Native setters unrelated to this injury accept their ordinary defaults.
    return setmetatable(part, { __index = function(_, key)
        if string.lower(string.sub(key, 1, 3)) == "set" then return nothing end
    end })
end
local occupants, blocked, stairs, late, starts = {}, false, false, false, 0
local square = { getX = function() return 101 end, getY = function() return 202 end,
    HasStairs = function() return stairs end,
    TreatAsSolidFloor = function(q) return not q.hole end,
    getBrokenGlass = function(q) return q.glass end,
    haveFire = function(q) return q.fire == true end,
    getVehicleContainer = function(q) return q.vehicle end,
    isVehicleIntersecting = function(q) return q.overlap == true end,
    getZ = function() return 1 end, getMovingObjects = function() return list(occupants) end }
local function floorAt(x,y,z) if x == 101 and y == 202 and z == 1 then return square end end
function getCell() return { getGridSquare = function(_, x,y,z) return floorAt(x,y,z) end } end
SC.GameplayUtil = { gridSquare = floorAt, isClearActorSpawnSquare = function() return not blocked end }
local helper, interrupted, suspended, dormant, reads = {}, false, nil, nil, 0
function getSpecificPlayer(slot) if slot == 0 then return helper end end
local provider = { testOnly = true, kind = SC.Identity.providers.native }
assert(SC.Actor._setProviderForTests(provider))
local function patient()
    local a = { __class = "IsoSurvivor", data = {}, stock = {}, setHealth = nothing }
    local left, right = leg("LowerLeg_L"), leg("LowerLeg_R")
    local body = { setInfected = nothing, setInfectionTime = nothing,
        setInfectionMortalityDuration = nothing, setOverallBodyHealth = nothing }
    function body:getBodyParts() return list({ left, right }) end
    function body:getBodyPart(key) return self[key] end
    body.LowerLeg_L, body.LowerLeg_R = left, right
    function a:getBodyDamage() return body end
    local inventory = { getItems = function() return list(a.stock) end }
    function a:getInventory() return inventory end
    function a:getModData() return self.data end
    function a:getCurrentSquare() return square end
    function a:getX() return self.x or 101.625 end
    function a:getY() return self.y or 202.375 end
    function a:getZ() return 1 end
    function a:holdCompanionInjury() return true end
    function a:bindCompanionInjuryBed(foot)
        self.binds = (self.binds or 0) + 1
        if foot.refuse then return false end
        self.foot = foot
        return true
    end
    function a:hasCompanionInjuryBed() return self.foot ~= nil end
    function a:isCompanionOnInjuryBed() return self.foot ~= nil and not self.lifting end
    function a:hasCompanionRescuePost() return interrupted end
    function a:companionRescuePost(player, linked)
        if suspended and player == helper and linked == false then
            return list({ suspended.x, suspended.y, suspended.z })
        end
    end
    function a:companionDormantPost(player, linked, isRight)
        reads = reads + 1
        local current = G.byId(id)
        if current and current.actor == self and player == helper and linked == false
            and isRight == (current.rescueLeg == "right") then return dormant end
    end
    function a:restoreInjuryPosition(x, y, z)
        check(x == 101.625 and y == 202.375 and z == 1, "restore patient offset before registration")
        if late then return false end
        self.x, self.y = x, y
        return true
    end
    function a:isDead() return false end
    function a:getVehicle() return nil end
    return a, left, right
end
function SC.Actor.spawn(at, input)
    check(at == square, "only the verified landing is used")
    starts = starts + 1
    local fresh = patient()
    local ready, reason = input.initialize(fresh, input)
    if not ready then return nil, "actor initialization failed: " .. tostring(reason) end
    return fresh, assert(G.register(fresh, input))
end
local a, _, right = patient()
local entry = assert(G.register(a, { id = id, recruited = true, state = { order = { current = "follow" } } }))
right.time = 12.25
local ordinary = assert(P.captureRecord(entry))
check(ordinary.rescueLeg == nil and ordinary.order.current == "follow", "ordinary fracture keeps its order")
-- This group owns saved state. The movement group covers acquiring the post.
entry.rescueLeg = "right"
check(R.mobility(a) == "down", "marked native fracture")
local fallback = R.savePosition
local post = { x = 100, y = 202, z = 1 }
R.savePosition = function(record, actor)
    assert(record == entry and actor == a)
    return post
end
local saved = assert(P.captureRecord(entry))
post.x = 101
check(saved.rescueLeg == "right" and saved.position.x == 100 and saved.order.anchor.x == 100
    and saved.order.current == "stay" and entry.state.order.current == "follow", "copied Stay post only in save")
R.savePosition = function() return nil, "unsafe" end
check(not P.captureRecord(entry), "unsafe landing cannot reuse a stale post")
R.savePosition = fallback
local plain = assert(P.captureRecord(entry))
plain.order = { current = "regroup", anchor = { x = 120, y = 206, z = 0 } }
check(plain.position.x == 101.625 and plain.position.y == 202.375, "unlinked patient remains on the real square")
interrupted, suspended = true, { x=100.375, y=202.5, z=0 }
local landingOnly = assert(P.captureRecord(entry))
suspended.x = 99
check(landingOnly.position.x==100.375 and landingOnly.position.z==0
    and landingOnly.order.anchor.x==100.375 and landingOnly.order.anchor.z==0
    and entry.runtime.lastStablePosition.x==101.625 and entry.runtime.lastStablePosition.z==1,
    "interrupted post copied only to the saved position and Stay anchor")
suspended = nil
check(not P.captureRecord(entry),"blocked interrupted landing cannot reuse the live cache")
do
    local runtime = entry.runtime
    local original, when = runtime.lastStablePosition, runtime.lastStablePositionAt
    dormant = list({ 101.875, 202.125, 1 })
    check(not P.captureRecord(entry) and not P.noteStablePosition(entry) and not R.savePosition(entry, a)
        and reads == 0, "only the world transaction can use a dormant post")
    suspended = { x = 101, y = 202, z = 0.5 }
    check(not P.save({}) and reads == 0, "malformed normal landing cannot ask for a dormant post")
    suspended = nil
    local stock = { getFullType = function() return "Base.Pencil" end,
        getModData = function() return { tag = "transferred" } end }
    a.stock[1] = stock
    local written, doc = P.save({})
    check(written and reads == 1 and doc.companions[id].inventory.roots[1].modData.tag == "transferred",
        "immediate save uses fresh stock at the dormant post")
    a.stock[1] = nil
    right.time = 11.5
    local updated, latest = P.save({})
    local row = updated and latest.companions[id]
    check(row and #row.inventory.roots == 0 and row.vitals.parts[2].fractureTime == 11.5
        and row.position.x == 101.875 and row.position.y == 202.125 and row.order.current == "stay"
        and row.order.anchor.x == row.position.x and row.order.anchor.y == row.position.y,
        "transferred pencil absent and current injury preserved on the exact post")
    check(runtime.lastStablePosition == original and original.x == 101.625 and runtime.lastStablePositionAt == when
        and entry.state.order.current == "follow" and a:getX() == 101.625, "live position and order untouched")
    provider.kind = SC.Identity.providers.test
    check(not SC.Actor.dormantPatientPost(a, helper, false, true), "non-native provider has no dormant post")
    provider.kind = SC.Identity.providers.native
    for _, xyz in ipairs({ {101.5, 202.5}, {101.5, 202.5, 1, 0}, {101, 202, 0.5}, {-1, 202, 1} }) do
        dormant = list(xyz)
        check(not P.save({}), "invalid dormant witness refused")
    end
    dormant = nil
    check(not P.save({}) and ModData.getOrCreate(SC.Identity.worldSaveKey).document.companions[id].position.x
        == 101.875, "no witnessed point leaves the prior document intact")
    right.time = 12.25
end
interrupted = false
check(P.loadedRecoverySquare(entry) == square, "clear landing available")
stairs = true
check(P.loadedRecoverySquare(entry) == nil, "even a flat staircase seam refuses restoration")
stairs = false
occupants[1] = {}
check(not P.loadedRecoverySquare(entry), "player on the landing delays recovery")
occupants[1] = nil
blocked = true
check(not P.loadedRecoverySquare(entry), "blocked post is deferred")
blocked = false
for _, method in ipairs({ "getBrokenGlass", "getVehicleContainer" }) do
    local ok, absent = SC.Call.method(square, method)
    check(ok == true and absent == nil and P.loadedRecoverySquare(entry) == square,
        "a successful nil read means no hazard for " .. method)
end
for _, method in ipairs({ "TreatAsSolidFloor", "HasStairs", "getBrokenGlass", "haveFire",
    "getVehicleContainer", "isVehicleIntersecting", "getMovingObjects" }) do
    local read = square[method]
    square[method] = nil
    check(SC.Call.method(square, method) == false and not P.loadedRecoverySquare(entry),
        "unreadable " .. method .. " refuses recovery")
    square[method] = read
end
local function invalid(change, label)
    local row = assert(P.captureRecord(entry))
    change(row)
    local clean, reason = P._validateRecordForTests(id, row)
    check(not clean and reason == "invalid rescue injury record", label)
end
invalid(function(row) row.position.z = 0.5 end, "no resting point between floors")
invalid(function(row) row.rescueLeg = "RIGHT" end, "invalid leg")
invalid(function(row) row.vitals.parts[2] = nil end, "missing fracture")
invalid(function(row) row.vitals.parts[2].fractureTime = "5" end, "nonnumeric fracture")
invalid(function(row) row.vitals.parts[1].type = "LowerLeg_R" end, "duplicate fracture")
invalid(function(row) row.vitals.parts[4] = { type = "LowerLeg_R", fractureTime = 9 } end, "sparse fracture list")

G.unregister(a)
do
    check(P.hasBlockedPatient() == false, "a previous patient snapshot does not imply a blocked return")
    local life = SC.CompanionLife
    local function receipt(value) return value end
    SC.CompanionLife = { copyDeparture = receipt, copyTurning = receipt, restore = function() return true end }
    occupants[1] = {}
    local function excluded(change, reason)
        local copy = assert(SC.StableValue.copyStrict(plain, { maxDepth = 32, maxEntries = 131072, path = "$" }))
        change(copy)
        SC_TEST_SET_WORLD_STORE({ document = { schema = SC.Identity.saveSchema, companions = { [id] = copy } } })
        assert(P.restore({}))
        check(P.pendingRestoreStatus(id) == "waiting_environment" and not P.hasBlockedPatient(), reason)
    end
    excluded(function(r) r.sendAway = {} end, "no return notice for a dismissal")
    excluded(function(r) r.turning = {} end, "no return notice for a turning companion")
    excluded(function(r) r.vitals.health = 0 end, "no return notice with zero health")
    excluded(function(r) r.vitals.overallHealth = 0 end, "no return notice with zero body health")
    occupants[1], SC.CompanionLife = nil, life
end
local function reload(row)
    SC_TEST_SET_WORLD_STORE({ document = { schema = SC.Identity.saveSchema, companions = { [id] = row } } })
    occupants[1] = {}
    assert(P.restore({}))
    check(P.pendingRestoreStatus(id) == "waiting_environment" and not G.byId(id), "occupied exact post stays pending")
    check(P.hasBlockedPatient(), "waiting describes the obstruction regardless of leg recovery")
    occupants[1] = nil
    SC_TEST_CLOCK = SC_TEST_CLOCK + SC.Config.get("restoreIntervalMs") + 1
    P.restorePulse({})
    local restored = G.byId(id)
    check(restored and not P.isPending(id) and restored.state.order.current == "stay", "patient restored at post")
    check(not P.hasBlockedPatient(), "no return notice for a live patient")
    return restored
end
local function savedCare(relief)
    return { owner = "qa.home", key = "partner", id = id, part = "LowerLeg_R",
        lastMeal = { fullType = "Base.Crisps", interrupted = false, hungerRelief = relief, worldAgeHours = 2 },
        lastBandage = { kind = "bandage", state = "completed", by = "companion", helperId = "sc-other",
            fullType = "Base.Bandage", worldAgeHours = 1 } }
end
plain.source, plain.key, plain.patientCare = "qa.home", "partner", savedCare(0.25)
local revived = reload(plain)
check(revived.patientCare and revived.patientCare.lastMeal.hungerRelief == 0.25
    and revived.patientCare.lastBandage.helperId == "sc-other", "care survives a blocked return")
do
    local old = revived.patientCare
    local fresh = assert(P.captureRecord(revived))
    check(fresh.patientCare and fresh.patientCare.lastMeal ~= old.lastMeal and old ~= plain.patientCare
        and fresh.patientCare.lastMeal.hungerRelief == 0.25, "chart detached on capture")
    for field, invalid in pairs({ owner = "qa.other", key = "other", id = "sc-other", part = "LowerLeg_L" }) do
        fresh.patientCare = savedCare(0.25)
        fresh.patientCare[field] = invalid
        local clean = assert(P._validateRecordForTests(id, fresh))
        check(not clean.patientCare, "wrong care " .. field .. " dropped safely")
    end
    fresh.patientCare = savedCare(-1)
    fresh.patientCare.lastBandage.helperId = id
    fresh.patientCare.fake = function() end
    local data = assert(P._validateRecordForTests(id, fresh)).patientCare
    check(data and not data.fake and not data.lastMeal and not data.lastBandage, "discard stray or impossible facts")
end
check(revived.rescueLeg == "right" and R.mobility(revived.actor) == "down"
    and revived.actor:getBodyDamage().LowerLeg_R.time == 12.25, "exact injury survives replacement")

-- Save across a hand-off, after capture and before publication.
local function staged(change, expectFailure)
    local clock, changed = getTimestampMs, false
    getTimestampMs = function() SC_TEST_CLOCK = SC_TEST_CLOCK + 0.2 return SC_TEST_CLOCK end
    local ok, why, job = P.requestScheduledSave({})
    assert(ok and job, why)
    local status, document
    for i = 1, 1000 do
        status, document = P.pulse()
        if status ~= "yielded" then break end
        if not changed and job.phase == "commit" then
            change()
            changed = true
        end
    end
    getTimestampMs = clock
    if expectFailure then
        check(changed and job.restartAttempts > 0 and status == "failed"
            and string.find(tostring(document), "actor has no stable position", 1, true),
            "a vanished dormant witness aborts publication after revalidation")
        SC_TEST_CLOCK = SC_TEST_CLOCK + SC.Config.get("persistenceRetryDelayMs") + 101
        return
    end
    check(changed and status == "complete", "interleaved save completed: " .. tostring(document))
    return document.companions[id], job
end
-- The body still owns the clear square beside the bed. Supply only the
-- native grid, reservation and posture methods at the binding boundary.
do
    local u, downtime = SC.GameplayUtil, SC.Downtime
    local grid, pieces = {}, {}
    function grid:getWidth() return 2 end
    function grid:getHeight() return 2 end
    function grid:getSpriteGridPosX(sprite) return sprite.x - 99 end
    function grid:getSpriteGridPosY(sprite) return sprite.y - 201 end
    local sleeper = { isOnBed = function() return true end }
    for y = 201, 202 do
        for x = 99, 100 do
            local piece = { x = x, y = y, name = "bed_" .. x .. "_" .. y }
            function piece:getX() return self.x end
            function piece:getY() return self.y end
            function piece:getZ() return 1 end
            function piece:getCurrentSquare() return self end
            function piece:getObjects() return list(self.missing and {} or { self }) end
            function piece:getMovingObjects() return list(self.asleep and { sleeper } or {}) end
            function piece:getSpriteName() return self.name end
            function piece:getSprite() return self end
            function piece:getSpriteGrid() return grid end
            function piece:getProperties() return self end
            function piece:get(tag)
                if tag == "BedType" then return "good" end
                if tag == "CustomName" then return "Bed" end
            end
            pieces[#pieces + 1] = piece
        end
    end
    SC.GameplayUtil = {
        call = function(o, name, ...) if o and o[name] then return o[name](o, ...) end end,
        squareOf = function(o) return o:getCurrentSquare() end,
        position = function(o) return o:getX(), o:getY(), o:getZ() end,
        gridSquare = function(x, y, z)
            for _, piece in ipairs(pieces) do
                if piece.x == x and piece.y == y and z == 1 then return piece end
            end
            return floorAt(x, y, z)
        end,
        isClearActorSpawnSquare = u.isClearActorSpawnSquare,
    }
    SC.Downtime = { bedReserved = function(piece, who) return piece.held and who == revived.actor end }
    local actor, far, head, foot = revived.actor, pieces[1], pieces[2], pieces[4]
    local at = { x = 100, y = 202, z = 1 }
    far.missing = true
    R.tryBed(revived, at)
    check(not actor.binds, "incomplete bed refuses before native binding")
    far.missing, far.asleep = nil, true
    R.tryBed(revived, at)
    check(not actor.binds, "sleeper on opposite corner prevents binding")
    far.asleep, far.held = nil, true
    R.tryBed(revived, at)
    check(not actor.binds, "reserved corner prevents binding")
    far.held = nil
    R.tryBed(revived, { x = 99, y = 202, z = 1 })
    check(not actor.binds, "post must be immediately beside the foot")
    foot.refuse = true
    R.tryBed(revived, at)
    check(actor.binds == 1 and not revived.patientBed and not R.bedOccupant(foot), "native refusal leaves no claim")
    foot.refuse = nil
    R.tryBed(revived, at)
    check(actor.binds == 2 and actor.foot == foot and revived.patientBed.sprite == foot.name, "admitted foot")
    for _, piece in ipairs(pieces) do
        check(SC.BedGeometry.occupant(piece, helper) == actor and not SC.BedGeometry.occupant(piece, actor),
            "only the patient can reuse any part of the occupied bed")
    end
    check(R.onMattress(actor, foot) and R.onMattress(actor, head)
        and not R.onMattress(actor, far) and not R.onMattress(actor, square), "only the patient's column is clickable")
    actor.lifting = true
    check(not R.onMattress(actor, head) and R.currentBed(revived), "lifting hides the hit target without losing the binding")
    actor.lifting = nil
    local row = assert(P.captureRecord(revived))
    check(row.patientBed ~= revived.patientBed and row.patientBed.x == at.x and row.patientBed.sprite == foot.name
        and row.position.x == 101.625 and row.position.y == 202.375, "separate bed snapshot and exact floor post")
    row.patientBed.x = 100.5
    check(not assert(P._validateRecordForTests(id, row)).patientBed and revived.patientBed.x == at.x,
        "malformed optional bed discarded without affecting the patient")
    row.patientBed.x = at.x
    G.unregister(actor)
    revived = reload(row)
    check(revived.actor ~= actor and revived.actor.foot == foot and R.bedOccupant(head) == revived.actor
        and not R.onMattress(actor, foot), "cold restore rebinds only the new registered actor")
    local result, proof = staged(function() revived.actor.foot = nil end)
    check(proof.restartAttempts > 0 and not result.patientBed and not R.bedOccupant(foot),
        "native binding lost at commit invalidates the saved claim")
    G.unregister(revived.actor)
    foot.name = "replacement"
    revived = reload(row)
    check(not revived.actor.binds and not revived.patientBed and R.mobility(revived.actor) == "down",
        "changed sprite restores the injured patient at the original floor post")
    SC.GameplayUtil, SC.Downtime = u, downtime
end
do
    local result, proof = staged(function() revived.patientCare = savedCare(0.1) end)
    check(proof.restartAttempts > 0 and result.patientCare.lastMeal.hungerRelief == 0.1,
        "recapture care changed before publishing a scheduled save")
    revived.source, revived.key, revived.patientCare = nil, nil, nil
    plain.source, plain.key, plain.patientCare = nil, nil, nil
end
local moving = { x = 116, y = 202, z = 1 }
R.savePosition = function() return moving end
local landing = staged(function() moving.x = 117 end)
check(landing.position.x == 117 and landing.order.anchor.x == 117, "last verified landing at commit")
local released = staged(function() moving = nil end)
check(released.position.x == 101.625 and released.order.anchor.x == 101.625, "release before commit uses current post")
R.savePosition = fallback

local stopped = staged(function()
    interrupted, suspended = true, { x=100.625, y=202.5, z=0 }
end)
check(stopped.position.x==100.625 and stopped.order.anchor.x==100.625
    and stopped.position.z==0 and stopped.order.anchor.z==0
    and revived.runtime.lastStablePosition.x==101.625, "interruption at commit uses checked save-only post")
interrupted, suspended = false, nil

do
    local runtime = revived.runtime
    local live, when = runtime.lastStablePosition, runtime.lastStablePositionAt
    local current = revived.actor:getBodyDamage().LowerLeg_R
    local stock = revived.actor.stock
    stock[1] = { getFullType = function() return "Base.Pencil" end }
    interrupted, dormant = true, list({101.25, 202.75, 1})
    local final, job = staged(function()
        stock[1] = nil
        current:setFractureTime(12)
        current:setSplint(true, 0.5)
        current:setSplintItem("Base.Plank")
        dormant = list({101.625, 202.375, 1})
    end)
    local injury = final.vitals.parts[2]
    check(job.actorAttempts[id] and #final.inventory.roots == 0 and injury.splint and injury.splintFactor == 0.5
        and injury.splintItem == "Base.Plank" and injury.fractureTime == 12, "dormant recapture after transfer and care")
    local before = reads
    local newer = staged(function() dormant = list({101.75, 202.125, 1}) end)
    check(reads == before + 2 and newer.position.x == 101.75 and newer.order.anchor.y == 202.125
        and runtime.lastStablePosition == live and live.x == 101.625 and runtime.lastStablePositionAt == when,
        "scheduled commit revalidates the exact dormant post without moving the patient")
    local prior = ModData.getOrCreate(SC.Identity.worldSaveKey).document
    staged(function() dormant = nil end, true)
    check(ModData.getOrCreate(SC.Identity.worldSaveKey).document == prior,
        "a vanished dormant witness leaves the last complete document assigned")
    interrupted, dormant = false, nil
    G.unregister(revived.actor)
    SC_TEST_SET_WORLD_STORE({ document = { schema = SC.Identity.saveSchema, companions = { [id] = final } } })
    local count = starts
    square.glass = {}
    assert(P.restore({}))
    local function waiting(issue)
        local status = P.pendingSnapshot()[id]
        check(status and status.status == "waiting_environment" and status.attempts == 0
            and not status.firstAttemptAt and status.failureClass == "transient" and not G.byId(id)
            and not status.hasSpawnTicket and not status.quarantinedAt
            and string.find(status.reason, "resting position no longer clear", 1, true), issue)
        check(P.hasBlockedPatient(), "Status explains " .. issue)
    end
    local function pulse()
        SC_TEST_CLOCK = SC_TEST_CLOCK + SC.Config.get("restoreIntervalMs") + 1
        P.restorePulse({})
    end
    waiting("glass blocks the first activation")
    local retryAt = P.pendingSnapshot()[id].nextAt
    local old = SC.Handover
    SC.Handover = { retired = function(key, readOnly)
        assert(key == id and readOnly == true, "Status never creates a handover journal")
        return true
    end }
    check(not P.hasBlockedPatient(), "a successor is no longer a pending companion")
    SC.Handover = old
    local duplicate = patient()
    local active = assert(G.register(duplicate, { id = id, recruited = true }))
    check(not P.hasBlockedPatient(), "a registry owner suppresses the pending notice")
    active.runtime.inactive = true
    check(not P.hasBlockedPatient(), "a registry owner awaiting cleanup still suppresses the notice")
    G.unregister(duplicate)
    check(P.hasBlockedPatient() and P.pendingSnapshot()[id].nextAt == retryAt,
        "checking Status leaves the next attempt unchanged")
    local cell = getCell
    getCell = nothing
    pulse()
    check(P.pendingRestoreStatus(id) == "waiting_environment" and not P.hasBlockedPatient(),
        "an unloaded place is not a known obstruction")
    getCell = cell
    pulse()
    waiting("the blocked square is loaded again")
    local savedOk, resaved = P.save({})
    check(savedOk and resaved.companions[id].position.x == 101.625 and not resaved.factionActors[id]
        and #resaved.companions[id].inventory.roots == 0, "blocked raw row survives immediate resave")
    local again = staged(function() waiting("still waiting before scheduled resave") end)
    check(again and again.vitals.parts[2].splintItem == "Base.Plank" and again.order.anchor.y == 202.375
        and #again.inventory.roots == 0, "blocked raw row survives scheduled resave")
    for i = 1, SC.Config.get("restoreMaximumAttempts") + 1 do
        pulse()
        waiting("persistent glass cannot exhaust recovery attempts")
    end
    square.glass = nil
    for _, obstacle in ipairs({ "fire", "hole", "vehicle", "overlap" }) do
        square[obstacle] = true
        pulse()
        waiting("refuse " .. obstacle .. " before spawning")
        square[obstacle] = nil
    end
    check(starts == count, "no hidden spawn on a known hazard")
    late = true
    for i = 1, SC.Config.get("restoreMaximumAttempts") + 1 do
        pulse()
        waiting("a late resting collision remains transient")
    end
    check(starts == count + SC.Config.get("restoreMaximumAttempts") + 1, "late denial rechecked each interval")
    local spawn, poll = SC.Actor.spawn, SC.Actor.pollSpawn
    SC.Actor.spawn = function() return nil, "spawn_pending", {} end
    pulse()
    check(P.pendingRestoreStatus(id) == "spawn_pending" and not P.hasBlockedPatient(), "no notice during a native spawn")
    SC.Actor.pollSpawn = function() return nil, "provider is unavailable" end
    pulse()
    check(P.pendingRestoreStatus(id) == "waiting_environment" and not P.hasBlockedPatient(),
        "ordinary provider delays show no blocked spot")
    SC.Actor.spawn, SC.Actor.pollSpawn = spawn, poll
    late = false
    count = starts
    pulse()
    pulse()
    revived = G.byId(id)
    check(not P.hasBlockedPatient(), "the notice clears after the actual recovery")
    check(revived and not P.isPending(id) and starts == count + 1 and R.mobility(revived.actor) == "assisted"
        and revived.actor:getX() == 101.625 and revived.actor:getY() == 202.375
        and revived.actor:getBodyDamage().LowerLeg_R.time == 12, "one exact restoration after safe clearance")
end

-- Splint support and healing come from the native lower leg.
local legNow = revived.actor:getBodyDamage().LowerLeg_R
local splinted = staged(function()
    legNow:setSplint(true, 0.75)
    legNow:setSplintItem("Base.Plank")
end)
check(splinted.vitals.parts[2].splint and splinted.vitals.parts[2].splintItem == "Base.Plank",
    "treatment before commit retained")
local changed = staged(function() legNow:setSplintItem("Base.Splint") end)
check(changed.vitals.parts[2].splintItem == "Base.Splint", "change of splint material retained")
splinted = staged(function() legNow:setSplint(true, 0.625) end)
check(splinted.vitals.parts[2].splintFactor == 0.625, "change of splint quality retained")
local healing, progress = staged(function() legNow:setFractureTime(11.75) end)
check(healing.vitals.parts[2].fractureTime == 11.75 and not progress.actorAttempts[id]
    and progress.restartAttempts == 0, "healing before commit without retry")
G.unregister(revived.actor)
local supported = reload(healing)
check(supported.rescueLeg == "right" and R.mobility(supported.actor) == "assisted"
    and supported.actor:getBodyDamage().LowerLeg_R.factor == 0.625, "actual splint support restored")
local other = supported.actor:getBodyDamage().LowerLeg_L
other:setFractureTime(3.75)
supported.rescueLeg = "left"
check(R.mobility(supported.actor) == "down", "left injury is independent of the right splint")
local second = assert(P.captureRecord(supported))
G.unregister(supported.actor)
local hurt = reload(second)
check(hurt.rescueLeg == "left" and R.mobility(hurt.actor) == "down", "opposite leg splint does not confer support")
local refreshing = assert(P.captureRecord(hurt))
local healed, restarted = staged(function()
    hurt.actor:getBodyDamage().LowerLeg_L:setFractureTime(0)
    check(R.mobility(hurt.actor) == "independent" and not hurt.rescueLeg, "healed side cleared before commit")
end)
check(restarted.restartAttempts == 1 and healed.rescueLeg == nil and healed.vitals.parts[1].fractureTime == 0,
    "healing mid-save discards the obsolete marker and restarts once")
G.unregister(hurt.actor)
refreshing.vitals.parts[1].fractureTime = 0
check(reload(refreshing).rescueLeg == nil, "healed marker clears at registration")
-- One active faction actor, no second companion or sleeping owner. Use the
-- real garage eligibility and oddball ledger against a small faction import.
G.unregister(G.byId(id).actor)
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
function SC.Factions.export() return { groups = { [faction] = home } } end
function SC.Factions.restore(data) home = data.groups[faction] return true end
local resident, legNowLeft = patient()
legNowLeft.time = 11
local registered = assert(G.register(resident, { id = id, recruited = false, factionId = faction,
    factionRole = "leader", factionLeader = true, state = { order = { current = "faction_duty" } } }))
registered.rescueLeg = "left"
resident.data.SC_AnchorX, resident.data.SC_AnchorY, resident.data.SC_AnchorZ = 75, 80, 0
local wrote, doc = P.save({})
check(wrote and not doc.companions[id] and doc.factionActors[id], "sole resident owner " .. tostring(doc))
local row = doc.factionActors[id]
check(row.position.x == 101.625 and row.order.anchor.x == row.position.x
    and row.order.anchor.y == 202.375 and row.order.anchor.z == 1 and not row.recruited
    and row.order.current == "faction_duty" and row.factionId == faction and resident.data.SC_AnchorX == 75,
    "actual landing copied without rewriting duty or the live command")
interrupted, dormant = true, list({100.5, 202.75, 0})
local heldOk, heldDoc = P.save({})
local held = heldOk and heldDoc.factionActors[id]
check(held and not heldDoc.companions[id] and held.position.x == 100.5 and held.order.current == "faction_duty"
    and held.order.anchor.y == 202.75 and held.order.anchor.z == 0 and held.rescueLeg == "left"
    and resident.data.SC_AnchorX == 75, "dormant left patient retains only the exact resident duty")
home.members[1].actorId = "sc-garage-visitor"
check(not P.save({}), "mismatched resident cannot retain a dormant post")
interrupted, dormant = false, nil
check(not P.captureRecord(registered), "another garage resident cannot inherit the marker")
home.members[1].actorId, home.oddball.id = id, "window_spiffo_kevin"
check(not P.captureRecord(registered), "a different resident story cannot retain the injury")
G.unregister(resident)
local function rejected(change, label)
    local copy = assert(SC.StableValue.copyStrict(doc, { maxDepth = 32, maxEntries = 131072, path = "$" }))
    change(copy.factionActors[id], copy.factions.groups[faction], copy)
    SC_TEST_SET_WORLD_STORE({ document = copy })
    assert(P.restore({}))
    check(P.pendingRestoreStatus(id) == "quarantined" and not G.byId(id) and not P.retry(id), label)
    check(not P.hasBlockedPatient(), "no return notice for a quarantined record")
end
rejected(function(r) r.order.anchor.y = r.position.y + 1 end, "wrong post")
rejected(function(r) r.order.current = "stay" end, "wrong order")
rejected(function(r) r.recruited = true end, "no implicit recruitment")
rejected(function(r) r.factionRole = "visitor" end, "wrong role")
rejected(function(r) r.rescueLeg = "right" end, "wrong injury")
rejected(function(r) r.source, r.key = "addon", "visitor" end, "stranger identity")
rejected(function(r, g) g.members[1].actorId = "sc-garage-visitor" end, "different garage actor")
rejected(function(r, g) g.oddball.id = "window_spiffo_kevin" end, "different story")
rejected(function(r, g) g.oddball.bandageReceived = false end, "unfinished treatment")
rejected(function(r, g, d) d.oddballs.seeded[story].groupId = "another" end, "wrong seeded story")
rejected(function(r, g) g.members[1].hibernated = true end, "cannot double-own a sleeping member")
rejected(function(r, g, d) d.companions[id], d.factionActors[id] = r, nil end, "wrong bucket")
SC_TEST_SET_WORLD_STORE({ document = doc })
occupants[1] = {}
assert(P.restore({}))
check(P.pendingRestoreStatus(id) == "waiting_environment" and not G.byId(id), "resident waits for landing")
check(not P.hasBlockedPatient(), "a waiting faction resident stays out of companion Status")
occupants[1] = nil
SC_TEST_CLOCK = SC_TEST_CLOCK + SC.Config.get("restoreIntervalMs") + 1
P.restorePulse({})
local live = G.byId(id)
check(live and live.actor ~= resident and live.actor:getX() == row.position.x and live.rescueLeg == "left"
    and live.recruited == false and live.factionId == faction and live.factionRole == "leader"
    and live.factionLeader and live.state.order.current == "faction_duty"
    and live.state.order.anchor.y == 202.375 and R.mobility(live.actor) == "down",
    "cold resident recovered with same duty, actor identity and marker")
check(P.captureRecord(live) and SC.FolkRescue.patient(live, live.actor), "restored resident remains saveable")

SC_TEST_REPORT = "RESCUE_PERSISTENCE_KAHLUA_PASS checks=" .. checks
print(SC_TEST_REPORT)
