-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local API, Host, Arrivals = SC.API, SC.ApiHost, SC.People
local checks, logs = 0, {}
local nativePrint = print
print = function(message)
    if type(message) == "string" and message:find("[LivingFellows/api]", 1, true) then
        logs[#logs + 1] = message
    else
        nativePrint(message)
    end
end

local function check(value, message)
    checks = checks + 1
    assert(value, "V2 " .. checks .. ": " .. message)
end

local function refused(reason, path, result, actual, field)
    check(not result and actual == reason and field == path, "expected " .. reason .. " at " .. tostring(path)
        .. ", received " .. tostring(actual) .. " at " .. tostring(field))
end

local function addon(owner, version)
    return assert(API.addon({ id = owner .. ".people", name = "People " .. owner, version = "1", api = version or "1.3" }))
end

local function interaction(name, label)
    return { name = name, label = label or "Check supplies", available = function() return true end,
        run = function(id) return id end }
end

local function target(name, key, rule)
    return { name = name, modDataKey = key or ("V2_" .. name), rule = rule or "ignore" }
end

local owners = { "zeta", "mike", "delta", "charlie", "bravo", "alpha" }
local handles = {}
for _, owner in ipairs(owners) do handles[owner] = addon(owner) end
local alpha, rival, legacy = handles.alpha, handles.zeta, addon("legacy", "1.2")
check(not legacy.people and not legacy.interactions and not legacy.targets
    and not legacy.companions.adjust and not legacy.companions.zombify,
    "a pre-1.3 handle gained new surfaces")

local startupNora, startupOther = 0, 0
local staleStartup = function() error("an overwritten startup guard ran") end
refused("recruitment_binding_invalid", "key", alpha.people.bindRecruitment("alpha.people:reload", function() end))
refused("recruitment_binding_invalid", "callback", alpha.people.bindRecruitment("reload", {}))
check(alpha.people.bindRecruitment("reload", staleStartup)
    and alpha.people.bindRecruitment("reload", function(context)
        check(type(context.person) == "string" and context.stage == nil, "restored stranger context changed shape")
        startupNora = startupNora + 1
        return true
    end), "the owner could not replace a staged callback")
check(rival.people.bindRecruitment("reload", function() startupOther = startupOther + 1; return false end),
    "another owner could not stage its own namespaced key")
for index = 1, 63 do
    check(alpha.people.bindRecruitment("future-" .. index, function() return false end), "startup scope ended too early")
end
refused("recruitment_binding_limit_reached", "key", alpha.people.bindRecruitment("too-many", function() end))
check(alpha.people.bindRecruitment("future-1", function() return true end), "replacement at startup cap was refused")

local ownedTopic = assert(alpha.voice.define("greet", { common = { "Come on inside." } }))
local foreignTopic = assert(rival.voice.define("greet", { common = { "There's room at the table." } }))
local copiedInteraction = interaction("one", { translate = "UI_TestV2_Interaction" })
local copiedTarget = target("one", "V2_alpha")
refused("interaction_invalid", "available", alpha.interactions.define({ name = "bad", label = "Check",
    run = function() end }))
refused("target_rule_invalid", "modDataKey", alpha.targets.define(target("bad", "   ")))
refused("target_rule_invalid", "rule", alpha.targets.define(target("bad", "V2_bad", "other")))
refused("target_rule_invalid", "owner", alpha.targets.define({ name = "bad", modDataKey = "SomeKey",
    rule = "ignore", owner = "different.people" }))

check(alpha.interactions.define(copiedInteraction) and alpha.targets.define(copiedTarget),
    "valid interaction and target definitions were refused")
copiedInteraction.label.translate = "UI_TestV2_BadMutation"
copiedInteraction.run = function() error("authored table mutation replaced callback") end
copiedTarget.modDataKey = "V2_mutated"

local originalRegister = SC.Interactions.register
local boundInteractions = {}
SC.Interactions.register = function(owner, label, definition)
    local id, reason, path, rule = originalRegister(owner, label, definition)
    if id then boundInteractions[#boundInteractions + 1] = { id = id, label = label, definition = definition } end
    return id, reason, path, rule
end
for _, owner in ipairs(owners) do
    local handle = handles[owner]
    if owner ~= "alpha" then
        check(handle.interactions.define(interaction("one")), "normal interaction definition")
        check(handle.targets.define(target("one", "V2_" .. owner)), "normal target definition")
    end
    local secondLabel = owner == "alpha" and { translate = "UI_TestV2_Missing" } or "Take a note"
    check(handle.interactions.define(interaction("two", secondLabel)), "second interaction definition")
    check(handle.interactions.define(interaction("three")), "third interaction definition")
    check(handle.interactions.define(interaction("four")), "fourth interaction definition")
    check(handle.targets.define(target("two", "V2_" .. owner .. "_two", "priority")), "second target definition")
end
refused("interaction_taken", "name", alpha.interactions.define(interaction("one")))
refused("interaction_limit_reached", "name", alpha.interactions.define(interaction("five")))
refused("target_rule_taken", "name", alpha.targets.define(target("one")))
refused("target_rule_limit_reached", "name", alpha.targets.define(target("three")))

local topics = {}
SC.Dialogue = {
    define = function(topic, lines, owner)
        topics[topic] = owner
        return type(lines) == "table"
    end,
    has = function(topic) return topics[topic] ~= nil end,
    removeAddonVoice = function() end,
}
SCBridge = { addonEnglishText = function(key)
    if key == "UI_TestV2_Interaction" then return "Check their gear" end
end }
SC.State = { active = false }
refused("api_unavailable", nil, alpha.people.spawn({}))
check(Host.seal(), "the add-on definitions did not seal")
check(#boundInteractions == 16 and boundInteractions[1].id == "alpha.people:one"
    and boundInteractions[1].label == "People alpha"
    and boundInteractions[1].definition.label.translate == "UI_TestV2_Interaction"
    and boundInteractions[1].definition.run("sc-check") == "sc-check", "seal order, label or defensive copy changed")
for _, entry in ipairs(boundInteractions) do
    check(entry.id ~= "alpha.people:two" and not entry.id:match("^zeta%."),
        "missing English or the global limit still bound an interaction")
end
local function hasLog(fragment)
    for _, message in ipairs(logs) do
        if message:find(fragment, 1, true) then return true end
    end
    return false
end
check(hasLog("alpha.people:two: label") and hasLog("text_key_not_found"),
    "the rejected English key lost its definition path or reason")
check(hasLog("zeta.people:one: name") and hasLog("interaction_limit_reached"),
    "the global interaction refusal lost its owner/name or reason")
local zombieFacts = { call = function(_, name)
    if name == "hasModData" then return true end
    return { V2_alpha = true, V2_mutated = true }
end }
check(SC.TargetRules.match({}, zombieFacts) == "ignore", "the original copied target rule did not bind")
zombieFacts.call = function(_, name)
    if name == "hasModData" then return true end
    return { V2_zeta = true, V2_mutated = true }
end
check(SC.TargetRules.match({}, zombieFacts) == nil, "load order bypassed the global target cap or original data copy")
refused("api_sealed", nil, alpha.targets.define(target("closed")))

local nativeJournal, tickets, records = nil, {}, {}
local tile = { x = 5, y = 0, z = 0 }
function tile:getCell() return self end
function tile:getChunk() return self end
function tile:isSolid() return false end
function tile:isSolidTrans() return false end
function tile:isFree(checkMoving) return not checkMoving or self.movingSubject == nil end
function tile:TreatAsSolidFloor() return true end
function tile:isSafeToSpawn() return true end
local start = { x = 0, y = 0, z = 0 }
getSpecificPlayer = function(index) if index == 0 then return start end end
getGameTime = function() return { getWorldAgeHours = function() return 22 end } end
SC.GameplayUtil = {
    isSafeSpawnSquare = SC.GameplayUtil.isSafeSpawnSquare,
    call = function(object, method, ...)
        if object and object[method] then return object[method](object, ...), true end
        return nil, false
    end,
    position = function(position) return position.x, position.y, position.z end,
    gridSquare = function() return tile end,
    config = function(key) assert(key == "maxCompanions"); return 16 end,
    isDead = function() return false end,
}
SC.Registry = {
    byId = function(id) return records[id] end,
    isValidId = function(id) return type(id) == "string" and id:sub(1, 3) == "sc-" end,
    isActive = function(actor, id) return records[id] and records[id].actor == actor end,
    living = function()
        local list = {}
        for _, record in pairs(records) do list[#list + 1] = record.actor end
        return list
    end,
    records = function()
        local list = {}
        for _, record in pairs(records) do list[#list + 1] = record end
        return list
    end,
}
SC.Persistence = {
    restoreStatus = function() return true end,
    stagePeopleJournal = function(data) nativeJournal = data; return true end,
    pendingSnapshot = function() return {} end,
}
SC.SpawnSafety.checkArrival = function(square) return square == tile end
SC.PeopleSetup.profile = function(id, recruited, source, key)
    return { id = id, source = source, key = key, recruited = recruited }
end
SC.Actor = {
    checkBridge = function() return true end,
    beginSpawn = function(_, profile)
        tickets[#tickets + 1] = profile
        return profile
    end,
    pollSpawn = function(profile)
        local record = { id = profile.id, source = profile.source, key = profile.key, recruited = profile.recruited,
            actor = { id = profile.id } }
        assert(profile.initialize(record.actor, record))
        records[record.id] = record
        return record.actor
    end,
}
Host.views = {
    get = function(id) return records[id] and { id = id } end,
    readCompanion = function(id)
        local record = records[id]
        return record and record.recruited and { id = id, source = record.source } or nil
    end,
    readPerson = function(id)
        local record = records[id]
        return record and { id = id, source = record.source, recruited = record.recruited } or nil
    end,
}
SC.State.active = true

local function stranger()
    return { how = "appear", recruited = false, key = "visitor", at = { x = 5, y = 0, z = 0 },
        identity = { gender = "female", forename = "Nora" } }
end
local stockClaim = stranger()
stockClaim.owner, stockClaim.key = "builtin", nil
refused("spawn_invalid", "owner", Arrivals.spawn(stockClaim, nil, true))
local payload = stranger()
payload.owner = "zeta.people"
refused("spawn_invalid", "owner", alpha.people.spawn(payload))
payload.owner, payload.how = nil, "jump"
refused("spawn_invalid", "how", alpha.people.spawn(payload))
payload.how, payload.recruited = "appear", "false"
refused("spawn_invalid", "recruited", alpha.people.spawn(payload))
payload.recruited, payload.at.x = false, math.huge
refused("spawn_invalid", "at.x", alpha.people.spawn(payload))
payload.at.x, payload.greeting = 5, foreignTopic
refused("spawn_invalid", "greeting", alpha.people.spawn(payload))
payload.greeting, payload.identity.personality = ownedTopic, "invented"
refused("spawn_invalid", "identity.personality", alpha.people.spawn(payload))
payload.identity.personality, payload.kit = nil, { "Base.UnregisteredSupply" }
refused("spawn_invalid", "kit[1]", alpha.people.spawn(payload))
payload.kit, payload.canRecruit = nil, false
refused("spawn_invalid", "canRecruit", alpha.people.spawn(payload))
check(nativeJournal == nil and #tickets == 0, "malformed public requests reached the ledger")

payload.canRecruit = nil
tile.movingSubject = start
check(tile:isFree(false) and not tile:isFree(true), "fixture requires moving-only occupancy")
refused("square_unsafe", "at", alpha.people.spawn(payload))
check(nativeJournal == nil and #tickets == 0 and Arrivals.reservedCount() == 0,
    "occupied native origin consumed a reservation or dispatched an actor")
tile.movingSubject = nil

local permission, checksSeen, previousContext = false, 0, nil
payload.canRecruit = function(context)
    check(type(context) == "table" and type(context.person) == "string" and context.actor == nil
        and context.stage == nil and context ~= previousContext, "C2 callback context exposed private or reusable data")
    checksSeen, previousContext = checksSeen + 1, context
    context.person = "changed by the add-on"
    return permission
end
local ticket = assert(alpha.people.spawn(payload))
check(ticket == 1, "occupied origin consumed the first arrival handle")
local named = assert(alpha.people.find("visitor"))
check(payload.owner == nil and nativeJournal.requests[ticket].public == true
    and nativeJournal.requests[ticket].owner == "alpha.people", "authenticated ownership was not staged separately")
check(alpha.people.spawnStatus(ticket) == "pending", "own accepted request was not pending")
local failed, reason = rival.people.spawnStatus(ticket)
check(failed == "failed" and reason == "spawn_not_found" and rival.people.find("visitor") == nil,
    "foreign request or named person was exposed")
failed, reason = alpha.people.spawnStatus(ticket + 0.5)
check(failed == "failed" and reason == "spawn_not_found", "fractional request handle was accepted")
Arrivals.pulse()
local state, id = alpha.people.spawnStatus(ticket)
check(state == "spawned" and id == named
    and alpha.people.get(id).recruited == false and rival.people.get(id).source == "alpha.people"
    and alpha.companions.get(id) == nil, "neutral people snapshots lost exact identity")
check(SC.PeopleStrangers.canRecruit(records[id]) == false and checksSeen == 1,
    "a refused add-on stranger did not preserve its guard")
permission = true
check(SC.PeopleStrangers.canRecruit(records[id]) and checksSeen == 2, "same exact stranger could not become recruitable")
records[id].recruited = true
check(alpha.companions.get(id).source == "alpha.people" and legacy.companions.get(id).source == nil,
    "legacy and 1.3 companion getters disagreed on API version")
refused("recruitment_binding_unavailable", "key", alpha.people.bindRecruitment("visitor", function() return true end))

local reload = stranger()
reload.key, reload.canRecruit = "reload", function() return false end
local reloadTicket = assert(alpha.people.spawn(reload))
local reloadId = assert(alpha.people.find("reload"))
check(nativeJournal.requests[reloadTicket].guarded == true, "the saved pending guard was lost")
refused("recruitment_binding_unavailable", "key", rival.people.bindRecruitment("reload", function() return true end))
local runtimeSeen = 0
check(alpha.people.bindRecruitment("reload", function(context)
    check(context.person == reloadId, "runtime binding used a different pending identity")
    refused("recruitment_binding_unavailable", "key", alpha.people.bindRecruitment("reload", function() return false end))
    runtimeSeen = runtimeSeen + 1
    return true
end), "an exact guarded pending row could not bind")
Arrivals.pulse()
check(SC.PeopleStrangers.canRecruit(records[reloadId]) and runtimeSeen == 1 and startupNora == 0 and startupOther == 0,
    "a late actor activation bypassed an accepted runtime binding")
local oldActor = records[reloadId].actor
check(alpha.people.bindRecruitment("reload", function()
    records[reloadId].actor = { id = reloadId }
    return true
end), "runtime exact owner could not replace a settled guard")
check(not SC.PeopleStrangers.canRecruit(records[reloadId]), "actor substitution bypassed the exact live guard")
records[reloadId].actor = oldActor
local bootJournal = assert(Arrivals.export())
Arrivals.reset()
check(Arrivals.restore(bootJournal) and SC.PeopleStrangers.canRecruit(records[reloadId])
    and startupNora == 1 and startupOther == 0, "cold callback did not match the correct restored owner and person")
local stored = records[reloadId]
records[reloadId] = nil
SC.Persistence.pendingPeopleRecord = function(candidate) if candidate == reloadId then return stored end end
check(alpha.people.bindRecruitment("reload", function() return false end),
    "an exact unloaded guarded record could not be rebound")
records[reloadId] = stored
SC.Persistence.pendingPeopleRecord = nil
check(not SC.PeopleStrangers.canRecruit(stored), "a bound unloaded record ignored the replacement on load")
check(Arrivals.markFate(stored, "left"), "fixture could not retire the rebound stranger")
records[reloadId] = nil
refused("recruitment_binding_unavailable", "key", alpha.people.bindRecruitment("reload", function() return true end))

local unguarded = stranger()
unguarded.key = "unguarded"
assert(alpha.people.spawn(unguarded))
refused("recruitment_binding_unavailable", "key", alpha.people.bindRecruitment("unguarded", function() return true end))
Arrivals.pulse()
refused("recruitment_binding_unavailable", "key", alpha.people.bindRecruitment("unguarded", function() return true end))

local definite = stranger()
definite.key = "definite"
local begin = SC.Actor.beginSpawn
SC.Actor.beginSpawn = function() return nil, "bridge_unavailable" end
local refusedAfterAdmission = assert(alpha.people.spawn(definite))
failed, reason = alpha.people.spawnStatus(refusedAfterAdmission)
check(failed == "failed" and reason == "bridge_unavailable" and alpha.people.find("definite") == nil,
    "a definitive post-admission refusal hid its handle or lost its stable reason")
local uncertain = stranger()
uncertain.key = "unseen"
SC.Actor.beginSpawn = function() error("fixture native begin may have staged work") end
local ambiguous = assert(alpha.people.spawn(uncertain))
check(alpha.people.spawnStatus(ambiguous) == "pending", "durable uncertain start hid its handle")
SC.Actor.beginSpawn = begin
local cold = assert(Arrivals.export())
Arrivals.reset()
check(Arrivals.restore(cold), "cold journal rejected public admission marker")
Arrivals.pulse()
failed, reason = alpha.people.spawnStatus(ambiguous)
check(failed == "failed" and reason == "spawn_interrupted"
    and alpha.people.spawnStatus(ticket) == "spawned", "cold status lost its stable result or formerly closed receipt")

local private = stranger()
private.key, private.owner = "private", "alpha.people"
local internal = assert(Arrivals.spawn(private))
failed, reason = alpha.people.spawnStatus(internal)
check(failed == "failed" and reason == "spawn_not_found" and Arrivals.spawnStatus(internal) == "pending",
    "public status admitted a legacy private request")

local calls = {}
SC.CompanionLife = {
    sendAway = function(id, reason) calls.sendAway = { id, reason }; return true end,
    zombify = function(id, owner) calls.zombify = { id, owner }; return false, "zombify_unavailable" end,
}
SC.CompanionAdjust = {
    adjust = function(id, changes)
        if changes.health == nil then return nil, "adjustment_invalid", "health", "must be numeric" end
        return { health = changes.health }
    end,
}
refused("send_away_invalid", "reason", alpha.companions.sendAway(id, "split\nline"))
check(alpha.companions.sendAway(id, "Heading home") and calls.sendAway[1] == id
    and calls.sendAway[2] == "Heading home", "departure changed the exact actor or private reason")
refused("zombify_unavailable", nil, rival.companions.zombify(id))
check(calls.zombify[1] == id and calls.zombify[2] == "zeta.people", "turning lost the caller's identity")
refused("adjustment_invalid", "health", alpha.companions.adjust(id, {}))
check(alpha.companions.adjust(id, { health = 4 }).health == 4, "adjustment did not return measured data")

Arrivals.reset()
records = {}
local cancelled = stranger()
cancelled.key, cancelled.canRecruit = "cancelled", function() return false end
local cancelledHandle = assert(alpha.people.spawn(cancelled))
local cancelledId = alpha.people.find("cancelled")
check(alpha.people.bindRecruitment("cancelled", function() return true end), "pending candidate did not bind before refusal")
local clear, cleared = SC.PeopleStrangers.clearCurrentRecruitment
SC.PeopleStrangers.clearCurrentRecruitment = function(id)
    cleared = id
    return clear(id)
end
local poll = SC.Actor.pollSpawn
SC.Actor.pollSpawn = function() return nil, "square_unsafe" end
Arrivals.pulse()
SC.Actor.pollSpawn = poll
SC.PeopleStrangers.clearCurrentRecruitment = clear
check(alpha.people.spawnStatus(cancelledHandle) == "failed" and cleared == cancelledId,
    "a failed guarded arrival retained its runtime callback")

local guardedPending = stranger()
guardedPending.key, guardedPending.canRecruit = "cold_pending", function() return false end
local pendingHandle = assert(alpha.people.spawn(guardedPending))
local staged = assert(Arrivals.export())
local stagedId = staged.requests[pendingHandle].id
staged.named["zeta.people:cold_pending"] = { id = stagedId, request = pendingHandle }
Arrivals.reset()
check(Arrivals.restore(staged), "the stale named index fixture was not loaded")
refused("recruitment_binding_unavailable", "key",
    rival.people.bindRecruitment("cold_pending", function() return true end))
check(alpha.people.bindRecruitment("cold_pending", function() return true end),
    "the authenticated owner lost its exact pending guard across a cold load")

print = nativePrint
SC_TEST_REPORT = "API13_PEOPLE_PASS checks=" .. checks
