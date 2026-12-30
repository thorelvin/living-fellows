-- SPDX-License-Identifier: MIT
-- Exercise the production save, actor initialization and registry commit. Mock
-- the native body, empty inventory and floor occupancy at the spawn boundary.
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
local occupants, blocked, stairs = {}, false, false
local square = { getX = function() return 101 end, getY = function() return 202 end,
    HasStairs = function() return stairs end,
    getZ = function() return 1 end, getMovingObjects = function() return list(occupants) end }
local function floorAt(x,y,z) if x == 101 and y == 202 and z == 1 then return square end end
function getCell() return { getGridSquare = function(_, x,y,z) return floorAt(x,y,z) end } end
SC.GameplayUtil = { gridSquare = floorAt, isClearActorSpawnSquare = function() return not blocked end }
local function patient()
    local a = { __class = "IsoSurvivor", data = {}, setHealth = nothing }
    local left, right = leg("LowerLeg_L"), leg("LowerLeg_R")
    local body = { setInfected = nothing, setInfectionTime = nothing,
        setInfectionMortalityDuration = nothing, setOverallBodyHealth = nothing }
    function body:getBodyParts() return list({ left, right }) end
    function body:getBodyPart(key) return self[key] end
    body.LowerLeg_L, body.LowerLeg_R = left, right
    function a:getBodyDamage() return body end
    local inventory = { getItems = function() return list({}) end }
    function a:getInventory() return inventory end
    function a:getModData() return self.data end
    function a:getCurrentSquare() return square end
    function a:getX() return self.x or 101.625 end
    function a:getY() return self.y or 202.375 end
    function a:getZ() return 1 end
    function a:restoreInjuryPosition(x, y, z)
        check(x == 101.625 and y == 202.375 and z == 1, "restore patient offset before registration")
        self.x, self.y = x, y
        return true
    end
    function a:isDead() return false end
    function a:getVehicle() return nil end
    return a, left, right
end
SC.Actor = { spawn = function(at, input)
    check(at == square, "only the verified landing is used")
    local fresh = patient()
    assert(input.initialize(fresh, input))
    return fresh, assert(G.register(fresh, input))
end }

local helper, interrupted, suspended = {}, false, nil
function getSpecificPlayer(slot) if slot == 0 then return helper end end
SC.Actor.pendingPatientPost = function() return interrupted end
SC.Actor.patientPost = function(actor, player, linked)
    if G.byId(id).actor == actor and player == helper and linked == false then return suspended end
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
local function reload(row)
    SC_TEST_SET_WORLD_STORE({ document = { schema = SC.Identity.saveSchema, companions = { [id] = row } } })
    occupants[1] = {}
    assert(P.restore({}))
    check(P.pendingRestoreStatus(id) == "waiting_environment" and not G.byId(id), "occupied exact post stays pending")
    occupants[1] = nil
    SC_TEST_CLOCK = SC_TEST_CLOCK + SC.Config.get("restoreIntervalMs") + 1
    P.restorePulse({})
    local restored = G.byId(id)
    check(restored and not P.isPending(id) and restored.state.order.current == "stay", "patient restored at post")
    return restored
end
local revived = reload(plain)
check(revived.rescueLeg == "right" and R.mobility(revived.actor) == "down"
    and revived.actor:getBodyDamage().LowerLeg_R.time == 12.25, "exact injury survives replacement")

-- Save across a hand-off, after capture and before publication.
local function staged(change)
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
    check(changed and status == "complete", "interleaved save completed: " .. tostring(document))
    return document.companions[id], job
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
home.members[1].actorId = "sc-garage-visitor"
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
