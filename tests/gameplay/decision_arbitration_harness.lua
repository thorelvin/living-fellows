-- SPDX-License-Identifier: MIT
-- Standalone wiring and ownership matrix: decisions must be selectable,
-- reach their controllers, and release control for independent emergencies.
local SC, checks = LivingFellows, 0
local D, Supervisor = SC.Decision, SC.ActionSupervisor
local expeditionOffers = assert(SC.Expedition.decisionCandidates)
local holdDowntime = SC.Downtime.holdOwned
local clock, delegated, interrupted = 10000, nil, 0
local nativePhase, nativeOwner, nativeName = "none", nil, nil
local function check(value, message)
    checks = checks + 1
    if not value then error("decision arbitration check " .. checks .. ": " .. message) end
end
function getTimestampMs() return clock end
local function person(id, x)
    local value = { id = id, x = x or 0, y = 0, z = 0 }
    function value:getVehicle() return nil end
    function value:isMoving() return false end
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    return value
end
local actor, player = person("decision", 0), person("player", 2)
local function record(name)
    return function() delegated = name return true, name end
end
SC.Config._setForTests("followSettleMs", 0)
SC.Config._setForTests("followSettleStaggerMs", 0)
SC.GameplayUtil = {
    nowMs = function() return clock end,
    config = SC.Config.get,
    idOf = function(value) return value.id end,
    position = function(value) return value.x, value.y, value.z or 0 end,
    distance = function(first, second) return math.abs(first.x - second.x) end,
    distanceSq = function(first, second) return (first.x - second.x)^2 end,
    sameFloor = function(first, second) return (first.z or 0) == (second.z or 0) end,
    stableHash = function() return 1 end,
    isDead = function() return false end,
    isValidActor = function(value) return value ~= nil end,
    nativeHealth = function() return 100 end,
    squareOf = function(value) return value end,
    squareKey = function(value) return tostring(value.x) .. ":" .. tostring(value.y) .. ":" .. tostring(value.z or 0) end,
    loadedSquare = function(value) return value end,
    stop = record("stop"),
    move = function(_, _, intent) delegated = intent.action return true, intent.action end,
    isDue = function() return true end,
    actorState = function(_, runtime) return runtime end,
    diagnostic = function() end,
    call = function(value, name, ...)
        if value and type(value[name]) == "function" then return value[name](value, ...), true end
        return nil, false
    end,
    safeSubsystem = function(_, _, callback, ...)
        local okay, first, second = pcall(callback, ...)
        if not okay then return false, nil, first end
        return true, first, second
    end,
    sortByScoreDescending = function(values)
        table.sort(values, function(a, b)
            if a.score == b.score then return a.kind < b.kind end
            return a.score > b.score
        end)
    end,
}
local function quiet()
    return { threats = {}, allies = {}, immediateAttackers = {}, escapeSquares = {},
        threatCount = 0, immediateCount = 0, pressure = 0, closeThreatCount = 0,
        player = { danger = 0 } }
end
local function healthy()
    return { health = 100, alive = true, bleedingCount = 0, critical = false, downed = false }
end
local function order(kind)
    return { recruited = true, order = kind or "follow", followDistance = 3,
        moveMode = "walk", commandSerial = 1, personalityProfile = {} }
end
local function modules()
    nativePhase, nativeOwner, nativeName, delegated = "none", nil, nil, nil
    SC.Personality, SC.Objectives = nil, nil
    SC.Production = nil
    SC.Combat = { update = record("combat"), onlyUnreachableThreats = function() return false end }
    SC.Medical = { update = record("medical") }
    SC.Needs = { update = record("needs"), refill = record("water_refill") }
    SC.Downtime = { update = record("downtime"), holdOwned = holdDowntime }
    SC.BaseWork = { update = record("base_work") }
    SC.BaseLife = { isInside = function() return true end }
    SC.Encounter = { update = record("encounter"), peek = function() return nil end }
    SC.Logistics = { update = record("logistics") }
    SC.FieldWork = { update = record("field_work"), wants = function() return false end }
    SC.Expedition = { decisionCandidates = expeditionOffers,
        updateIntegration = record("expedition_delivery"),
        updateFishingPreparation = record("fishing_preparation") }
    SC.Fishing = { update = record("fishing") }
    SC.InfectionCrisis = { updateActor = record("infection_crisis") }
    SC.FactionBehavior = { update = record("faction") }
    SC.BaseAlert = { act = record("base_alert"), directiveFor = function() return nil end }
    SC.Autonomy = { update = record("autonomy") }
    SC.Positioning = {
        updateConversation = record("conversation"),
        formationTarget = function() return player end,
        shouldHold = function() return true end,
    }
    SC.Navigation = { request = record("navigation") }
    SC.NativeActions = {
        activityStatus = function() return nativePhase, nativeOwner, nativeName end,
        interruptOwnedActivity = function()
            interrupted = interrupted + 1
            nativePhase, nativeOwner = "none", nil
            return true, "interrupted"
        end,
        pacingStatus = function() return false end,
    }
end

do
    modules()
    local oldRescue, oldCommands = SC.HandoverRescue, SC.Commands
    local companion = person("search-order-provider", 0)
    local original = order("follow")
    local oldSite = { x = 1, y = 2, z = 0 }
    original.scavenge, original.scavengeTargetContainer = true, "old-container"
    original.scavengeRequestedCategory, original.scavengeMissionId = "old-category", "old-trip"
    original.scavengeSite, original.scavengeSiteRadius = oldSite, 50
    SC.Commands = { effective = function() return original end }
    local projected, reads, eligible, phase
    SC.HandoverRescue = { commands = function(_, _, commands) projected = commands return commands end }
    local expedition = SC.Expedition
    local site = { x = 6, y = 8, z = 0, buildingId = "current-site" }
    expedition.current = function() return { scout = { phase = phase } } end
    expedition.isMember = function(who) return who == companion end
    expedition.isFollower = function() return true end
    expedition.followDistanceFor = function() end
    expedition.roadFormationFor = function() end
    expedition.routeWaypointFor = function() end
    expedition.routeWaypointActiveFor = function() return false end
    local function canSearch() reads = reads + 1 return eligible end
    expedition.testSearchFor = canSearch
    expedition.testSearchTargetFor = function() if canSearch() then return "current-container" end end
    expedition.testSearchCategoryFor = function() if canSearch() then return "medicine" end end
    expedition.testSearchMissionIdFor = function() if canSearch() then return "current-trip" end end
    expedition.searchSiteFor = function() if canSearch() then return site end end
    expedition.searchSiteRadiusFor = function() if expedition.searchSiteFor() then return 9 end end
    expedition.searchOrderFor = function()
        if not canSearch() then return false end
        return true, "current-container", "medicine", "current-trip", site, 9
    end
    local function update(searchEnabled, currentPhase)
        reads, eligible, phase = 0, searchEnabled, currentPhase
        clock = clock + 1000
        D.update(companion, player, { snapshot = quiet() }, clock)
        check(projected ~= nil and reads == 1, "decision search projection evaluated eligibility " .. reads .. " times")
    end
    update(true, "searching")
    check(projected ~= original and projected.order == "stay" and projected.scavenge == true
        and projected.scavengeTargetContainer == "current-container"
        and projected.scavengeRequestedCategory == "medicine" and projected.scavengeMissionId == "current-trip"
        and projected.scavengeSite == site and projected.scavengeSiteRadius == 9,
        "a searching follower gets the six current fields on a copy")
    update(true, "walking")
    check(projected.order == "follow" and projected.scavenge == true,
        "probe eligibility without a searching phase does not stop the follower")
    update(false, "searching")
    check(projected.order == "follow" and projected.scavenge == false
        and projected.scavengeTargetContainer == nil and projected.scavengeRequestedCategory == nil
        and projected.scavengeMissionId == nil and projected.scavengeSite == nil
        and projected.scavengeSiteRadius == nil, "ineligible projection clears all stale search fields")
    check(original.scavenge == true and original.order == "follow"
        and original.scavengeTargetContainer == "old-container" and original.scavengeSite == oldSite,
        "decision projection leaves the original order intact")
    SC.HandoverRescue, SC.Commands = oldRescue, oldCommands
end

-- Selection and dispatch are both exercised. This is a wiring matrix, rather
-- than only calling each module directly and assuming Decision can reach it.
local rows = {
    { "medical", "medical", function(_, assessment) assessment.bleedingCount = 1 end },
    { "combat", "combat", function(snapshot)
        snapshot.threatCount, snapshot.immediateCount = 1, 1
    end },
    { "needs", "needs", function(_, _, needs)
        needs.hungry, needs.hunger, needs.emergency = true, 0.9, true
    end },
    { "water_refill", "water_refill", function(_, _, _, commands)
        commands.order = "base_duty"
        SC.Needs.refillDue = function() return true end
    end },
    { "base_work", "base_work", function(_, _, _, commands) commands.order = "base_duty" end },
    { "expedition_delivery", "expedition_delivery", function()
        SC.Expedition.integrationFor = function() return true end
    end },
    { "field_work", "field_work", function() SC.FieldWork.wants = function() return true end end },
    { "fishing", "fishing", function()
        SC.Expedition.fishingRequestFor = function() return { water = true } end
    end },
    { "fishing_preparation", "fishing_preparation", function()
        SC.Expedition.fishingPreparationFor = function() return { waiting = true } end
        SC.Expedition.fishingRequestFor = function() return { water = true } end
    end },
    { "logistics", "logistics", function()
        SC.Logistics.status = function() return { shouldManage = true, overloaded = true } end
    end },
    { "infection_crisis", "infection_crisis", function()
        SC.InfectionCrisis.intentFor = function() return { priority = 100 } end
    end },
    { "faction", "faction", function(_, _, _, commands)
        commands.recruited = false
        SC.FactionBehavior.intentFor = function() return { priority = 77, mode = "construction" } end
    end },
    { "encounter", "encounter", function(_, _, _, commands) commands.recruited = false end },
    { "scavenge", "encounter", function(_, _, _, commands)
        commands.order, commands.scavenge = "stay", true
    end },
    { "downtime", "downtime", function(_, _, _, commands) commands.order = "stay" end },
    { "follow", "stop", function() end },
    { "tactical", "navigation", function(_, _, _, commands)
        commands.order, commands.tacticalTarget = "move_to", { x = 20, y = 0, z = 0 }
    end },
    { "retreat", "navigation", function(snapshot, _, _, commands)
        commands.order = "retreat"
        snapshot.threatCount, snapshot.immediateCount = 1, 1
        snapshot.escapeSquares = { { square = { x = -10, y = 0, z = 0 } } }
    end },
    { "alert", "face_alert", function(snapshot)
        snapshot.sounds = { { kind = "companion_alert", x = 2, y = 0, time = clock, distanceSq = 4 } }
    end },
    { "base_alert", "base_alert", function(_, _, _, commands)
        commands.order = "base_duty"
        SC.BaseAlert.directiveFor = function() return { mode = "respond", score = 88 } end
    end },
    { "conversation", "conversation", function()
        SC.Positioning.activeConversation = function() return true end
    end },
}
for _, kind in ipairs({ "mental_episode", "grief_response", "purposeful_idle",
        "joy_response", "social_participant", "ritual" }) do
    rows[#rows + 1] = { kind, "autonomy", function()
        SC.Autonomy.intentFor = function() return { kind = kind, priority = 100 } end
    end }
end
for _, row in ipairs(rows) do
    modules()
    local snapshot, assessment, needs, commands = quiet(), healthy(), {}, order()
    row[3](snapshot, assessment, needs, commands)
    local candidates = D._evaluateForTests(actor, player, snapshot, commands,
        assessment, needs, {}, clock)
    local selected = D._selectWithHysteresisForTests({}, candidates, clock)
    check(selected and selected.kind == row[1], row[1] .. " can win arbitration")
    local handled, reason = D._delegateForTests(selected, actor, player,
        { snapshot = snapshot }, commands, snapshot, {})
    check(handled == true and delegated == row[2], row[1] .. " reaches its controller: " .. tostring(reason))
end

do
    modules()
    local oldCommands, isDue = SC.Commands, SC.GameplayUtil.isDue
    local searcher = person("building-search-cadence", 0)
    local commands, runtime = order("stay"), { snapshot = quiet() }
    commands.scavenge, commands.scavengeMissionId = true, "site-trip"
    commands.scavengeSite = { buildingId = "house" }
    commands.scavengeRequestedCategory = "medicine"
    SC.Commands = { effective = function() return commands end }
    SC.Expedition.isMember = function() return false end
    local encounter, survey = { haul = { count = 1 } }, {}
    local selection = { routeBatch = { {} }, routeSurvey = { navigationChoice = survey },
        siteRouteAccess = { siteId = "house" }, scavengeMissionId = "site-trip",
        scavengeRequestedCategory = "medicine", commandSerial = 1 }
    local start, dispatches, fastChecks = clock, 0, 0
    SC.Encounter.peek = function(value) return value == searcher and encounter or nil end
    SC.Encounter.update = function()
        dispatches = dispatches + 1
        encounter.selectionJob = selection
        return true, "checking_container_access"
    end
    SC.GameplayUtil.isDue = function(_, slot, interval, current)
        if slot == "decision_scavenge" then
            check(interval == 1000, "ordinary scavenging keeps its existing decision cadence")
            return (current - start) % 1000 == 0
        end
        if slot == "decision_site_route" then
            check(interval == 125, "a pending site survey uses its own staggered decision slot")
            fastChecks = fastChecks + 1
            return (current - start) % 125 == 0
        end
        return true
    end
    local function tickSearch(offset)
        clock = start + offset
        return D.update(searcher, player, runtime, clock)
    end
    check(tickSearch(0) and dispatches == 1 and fastChecks == 0,
        "the normal pulse starts the survey without touching the continuation slot")
    check(not tickSearch(60) and dispatches == 1 and fastChecks == 1,
        "a pending survey waits for its staggered turn")
    check(tickSearch(125) and dispatches == 2 and fastChecks == 2,
        "a due survey resumes through normal decision dispatch even while carrying earlier loot")
    selection.scavengeMissionId = "old-trip"
    check(not tickSearch(250) and dispatches == 2 and fastChecks == 2,
        "a stale expedition's survey never uses the fast slot")
    selection.scavengeMissionId = commands.scavengeMissionId
    encounter.task = { phase = "animate" }
    check(not tickSearch(375) and dispatches == 2 and fastChecks == 2,
        "an active loot task cannot reuse survey cadence for inventory work")
    encounter.task = nil
    survey.winnerId = "shelf"
    check(not tickSearch(500) and dispatches == 2 and fastChecks == 2,
        "a finished survey cannot use the fast slot for the next shortlist")
    survey.winnerId = nil
    runtime.snapshot.threatCount, runtime.snapshot.immediateCount = 1, 1
    check(tickSearch(625) and delegated == "combat" and dispatches == 2 and fastChecks == 2,
        "combat keeps decision priority over any survey continuation")
    runtime.snapshot = quiet()
    survey.winnerId = "shelf"
    check(tickSearch(1000) and dispatches == 3 and fastChecks == 2,
        "the original one-second dispatch still runs after continuations")
    SC.Commands, SC.GameplayUtil.isDue = oldCommands, isDue
end

do
    modules()
    local oldCommands, oldHabits, oldDue = SC.Commands, SC.Habits, SC.GameplayUtil.isDue
    local resident = person("stay-habit-resident", 0)
    local commands, runtime = order("stay"), { snapshot = quiet() }
    local encounter = { containerSearch = {} }
    local start, probes, visits, scavenges = clock, 0, 0, 0
    local kind = "drink_break"
    SC.Commands = { effective = function() return commands end }
    SC.Encounter.peek = function(value) return value == resident and encounter end
    SC.Encounter.update = function()
        scavenges = scavenges + 1
        return true, "searching_for_supplies"
    end
    SC.Habits = { observe = function() end, candidate = function()
        probes = probes + 1
        return { kind = kind }
    end }
    SC.GameplayUtil.isDue = function(_, slot, interval, current)
        if slot == "decision_stay_habit" then
            check(interval == 1500, "habit review uses ordinary downtime cadence")
            return (current - start) % 1500 == 0
        end
        return true
    end
    SC.Downtime.update = function(_, _, _, desiredKind)
        check(desiredKind == kind, "the cached preference dispatches only the actual habit kind")
        visits = visits + 1
        if visits < 3 then return true, visits == 1 and "settling" or "cooldown" end
        return false, "no_habit_supply"
    end
    commands.scavenge = true
    SC.Expedition.isMember = function() return false end
    check(D.update(resident, player, runtime, clock) and visits == 1 and scavenges == 0 and probes == 1,
        "an ordinary marked-free scavenging survey leaves time for an eligible Stay habit to settle")
    clock = start + 200
    check(D.update(resident, player, runtime, clock) and visits == 2 and scavenges == 0 and probes == 1,
        "a non-due pulse preserves settling without another habit probe or Scavenge call")
    clock = start + 1500
    check(D.update(resident, player, runtime, clock) and visits == 3 and scavenges == 1 and probes == 2,
        "real habit refusal releases ordinary Scavenge within the same decision")
    clock = start + 1700
    check(D.update(resident, player, runtime, clock) and visits == 3 and scavenges == 2 and probes == 2,
        "the failed preference is cleared so the next pulse does not repeatedly pause Scavenge")
    encounter.task = { phase = "animate" }
    local candidates = D._evaluateForTests(resident, player, quiet(), commands, healthy(), {}, {}, clock)
    check(candidates[1].kind == "scavenge" and probes == 2,
        "an exact active loot task wins without probing for optional habits")
    encounter.task, encounter.selectionJob = nil, { goal = "marked shelf" }
    commands.scavengeSite = { buildingId = "explicit_site" }
    candidates = D._evaluateForTests(resident, player, quiet(), commands, healthy(), {}, {}, clock)
    check(candidates[1].kind == "scavenge" and probes == 2,
        "an explicit site survey is never displaced by the ordinary Stay break")
    SC.Commands, SC.Habits, SC.GameplayUtil.isDue = oldCommands, oldHabits, oldDue
    clock = start
end

-- Assigned priority work beats optional packing/shelving. Actual overload,
-- urgent needs and combat keep their established precedence.
local alarmScores = { respond = 70, stand_to = 64, shake = 66, watch = 66 }
for _, mode in ipairs({ "routine", "overload", "medicine", "combat", "close", "crowded",
    "respond", "stand_to", "shake", "watch", "rescue" }) do
    modules()
    local snapshot, assessment, needs, commands = quiet(), healthy(), {}, order("base_duty")
    SC.BaseLife.priorityWorkFor = function() return { id = "assigned", priority = 5 } end
    SC.Logistics.status = function()
        return { shouldManage = alarmScores[mode] == nil, overloaded = mode == "overload" }
    end
    if mode == "medicine" then assessment.health, assessment.bleedingCount = 35, 2 end
    if mode == "combat" then snapshot.immediateCount, snapshot.threatCount = 1, 1 end
    if mode == "close" then snapshot.threatCount, snapshot.closeThreatCount = 1, 1 end
    if mode == "crowded" then snapshot.threatCount, snapshot.closeThreatCount, snapshot.pressure = 3, 3, 1 end
    if alarmScores[mode] then
        SC.BaseAlert = { directiveFor = function() return { mode = mode, score = alarmScores[mode] } end }
    end
    if mode == "rescue" then
        -- The player has one undressed wound: the lowest rescue there is.
        SC.Medical.assess = function()
            return { alive = true, health = 90, bleedingCount = 0, openWounds = 1 }
        end
    end
    local candidates = D._evaluateForTests(actor, player, snapshot, commands, assessment, needs, {}, clock)
    local selected = D._selectWithHysteresisForTests({}, candidates, clock)
    local wanted = mode == "routine" and "base_work" or mode == "overload" and "logistics"
        or (mode == "medicine" or mode == "rescue") and "medical"
        or alarmScores[mode] and "base_alert" or "combat"
    check(selected and selected.kind == wanted,
        "priority work preserves " .. mode .. " arbitration: " .. tostring(selected and selected.kind))
    SC.BaseAlert = nil
end

-- The pressure that preempts an active medical approach also holds back a new
-- rescue walk, so the two cannot restart and cancel it on every beat.
modules()
SC.Medical.assess = function()
    return { alive = true, health = 90, bleedingCount = 0, openWounds = 1 }
end
local function rescueOffered(snapshot)
    for _, candidate in ipairs(D._evaluateForTests(actor, player, snapshot, order("base_duty"),
            healthy(), {}, {}, clock)) do
        if candidate.kind == "medical" and candidate.detail and candidate.detail.mode == "rescue" then
            return true
        end
    end
    return false
end
local calm, pressed = quiet(), quiet()
calm.escapeSquares, pressed.escapeSquares = { {} }, { {} }
pressed.threatCount, pressed.pressure = 3, 2
check(rescueOffered(calm), "a calm medic is offered the rescue walk")
check(D._engagementPressure(pressed) >= 1.5 and not rescueOffered(pressed),
    "zombie pressure that preempts a medical approach holds back a new rescue walk")

-- A critical fellow that is bleeding, with zombies in sight but none close,
-- dresses the wound before fighting on; without a bleed it still fights.
do
    modules()
    local snapshot = quiet()
    snapshot.threatCount, snapshot.escapeSquares = 1, { {} }
    local critical = healthy()
    critical.health, critical.critical, critical.bleedingCount = 30, true, 1
    local selected = D._selectWithHysteresisForTests({}, D._evaluateForTests(actor, player, snapshot,
        order(), critical, {}, {}, clock), clock)
    check(selected and selected.kind == "medical",
        "BC01 a critical bleeding fellow with no zombie close dresses the wound: " .. tostring(selected and selected.kind))
    critical.bleedingCount = 0
    selected = D._selectWithHysteresisForTests({}, D._evaluateForTests(actor, player, snapshot,
        order(), critical, {}, {}, clock), clock)
    check(selected and selected.kind == "combat",
        "BC02 a critical fellow with no bleed still fights or retreats: " .. tostring(selected and selected.kind))
end

-- A friend still in its own fight is not walked to; one in a lull, or one
-- downed, still is.
do
    modules()
    local friend = person("bleeding-friend", 3)
    local friendDowned = false
    SC.Medical.assess = function(who)
        if who == friend then
            return { alive = true, health = 60, bleedingCount = 1, downed = friendDowned }
        end
        return healthy()
    end
    local friendSnapshot = quiet()
    SC.Medical.canTreatNow = function(_, snap)
        return type(snap) == "table" and (snap.closeThreatCount or 0) == 0
    end
    local priorSenses = SC.Senses
    SC.Senses = { cached = function(who) return who == friend and friendSnapshot or nil end }
    local helperSnapshot = quiet()
    helperSnapshot.escapeSquares, helperSnapshot.allies = { {} }, { { actor = friend } }
    check(rescueOffered(helperSnapshot), "RF01 a friend bleeding in a lull is walked to")
    friendSnapshot.threatCount, friendSnapshot.closeThreatCount = 1, 1
    check(not rescueOffered(helperSnapshot), "RF02 a friend still in its own fight is not")
    friendDowned = true
    check(rescueOffered(helperSnapshot), "RF03 unless it is downed")
    friendDowned = false
    local previousSkipsFight = SC.Config._setForTests("medicalRescueSkipsFightingFriend", false)
    check(rescueOffered(helperSnapshot), "RF04 the rule can be switched off")
    SC.Config._setForTests("medicalRescueSkipsFightingFriend", previousSkipsFight)
    SC.Senses = { cached = function() return nil end }
    check(rescueOffered(helperSnapshot), "RF05 without the friend's senses the old rule stands")
    SC.Senses = priorSenses
end

-- A work order scores below routine shelving, so shelving must stand aside:
-- a barricade worker otherwise shelves its surplus with the job in hand.
-- Direct orders (Move Here, Check Room, Interact) score below it too: a
-- companion sent somewhere shelved item by item until the order timed out.
-- Overload, cargo of a returned trip, a pending gift and a ready weapon still
-- come first, also with something to shelve. Every other chore (a medic's kit,
-- a better bag) waits for a direct order, not for other work.
for _, orderName in ipairs({ "work", "move_to", "check_room", "interact" }) do
    for _, mode in ipairs({ "shelving", "overload", "weapon", "gift", "cleanup", "harvest", "chore" }) do
        modules()
        SC.Logistics.status = function()
            return { shouldManage = true, overloaded = mode == "overload", weaponReady = mode == "weapon",
                giftPending = mode == "gift", fieldReturnCleanup = mode == "cleanup",
                fieldReturnCargo = mode == "harvest", medicKitDue = mode == "chore",
                surplus = mode ~= "chore" and { shelveOnly = true } or nil }
        end
        local candidates = D._evaluateForTests(actor, player, quiet(), order(orderName), healthy(), {}, {}, clock)
        local selected = D._selectWithHysteresisForTests({}, candidates, clock)
        local wanted = (mode == "shelving" or mode == "chore" and orderName ~= "work") and "tactical" or "logistics"
        check(selected and selected.kind == wanted, "a " .. orderName .. " order against " .. mode .. " selects "
            .. wanted .. ": " .. tostring(selected and selected.kind))
    end
end

-- A companion on its post doesn't leave it to put something away, but still
-- readies a gift; one resting at the camp does put things away.
for _, orderName in ipairs({ "stay", "guard", "base_duty" }) do
    for _, mode in ipairs({ "shelving", "gift" }) do
        modules()
        SC.Logistics.status = function()
            return { shouldManage = true, giftPending = mode == "gift", surplus = { shelveOnly = true } }
        end
        local offered = false
        for _, candidate in ipairs(D._evaluateForTests(actor, player, quiet(), order(orderName), healthy(), {}, {}, clock)) do
            if candidate.kind == "logistics" then offered = true end
        end
        check(offered == (mode == "gift" or orderName == "base_duty"),
            "a " .. orderName .. " order against " .. mode .. " offers logistics: " .. tostring(offered))
    end
end

modules()
SC.Logistics.yieldToWork = function() return false, "logistics_transfer_in_progress" end
local yielding, yieldingReason = D._delegateForTests({ kind = "base_work" }, actor, player,
    {}, order("base_duty"), quiet(), {})
check(yielding == true and delegated == "logistics",
    "base work polls an exact logistics transfer until it can safely yield")
SC.Logistics.yieldToWork = function() return true end
D._delegateForTests({ kind = "base_work" }, actor, player, {}, order("base_duty"), quiet(), {})
check(delegated == "base_work", "base work starts after logistics releases ownership")

-- A resident keeps an exact storage approach while ordinary camp work
-- has nothing ready to do, even if the next load audit omits shelving.
do
    modules()
    local cook = person("cook-shelving", 0)
    local commands, runtime = order("base_duty"), { snapshot = quiet() }
    commands.combatDoctrine = "weapons_free"
    local oldCommands = SC.Commands
    SC.Commands = { effective = function() return commands end }
    SC.Expedition.isMember = function() return false end
    local deposit, readyJob, cancelReason
    local cleaningSettlement = false
    local offerShelving = true
    local starts, advances, workStarts = 0, 0, 0
    local destination = { x = 6, y = 0, z = 0 }
    local zombie = { actor = person("attacking-zombie", 1), distanceSq = 1 }

    SC.BaseAlert.voiced = function() return true end
    SC.BaseLife.priorityWorkFor = function() return readyJob end
    SC.BaseWork.cleaningSettlement = function() return cleaningSettlement end
    SC.BaseWork.update = function()
        if not readyJob then return false, "no_base_job" end
        workStarts = workStarts + 1
        return true, "camp_job_started"
    end
    SC.Autonomy.intentFor = function()
        return { kind = "purposeful_idle", priority = 35 }
    end
    SC.Logistics.status = function()
        return { shouldManage = offerShelving, surplus = { shelveOnly = true } }
    end
    SC.Logistics.busy = function() return Supervisor.isCurrent(deposit) end
    SC.Logistics.ownsCampDeposit = function(value)
        return value == cook and Supervisor.isCurrent(deposit)
            and deposit.action == "logistics_deposit" and deposit.phase == "approaching"
    end
    SC.Logistics.progress = function()
        if not Supervisor.isCurrent(deposit) then return { phase = "idle" } end
        return { phase = "approach", itemType = "Base.Hammer", category = "tools" }
    end
    SC.Logistics.update = function(value)
        if not Supervisor.isCurrent(deposit) then
            starts = starts + 1
            deposit = assert(Supervisor.begin(value, {
                owner = "logistics", action = "logistics_deposit", phase = "approaching",
                targetKey = "Base.Hammer:camp-shelf", priority = Supervisor.Priority.WORK,
                metadata = { kind = "deposit", item = "Base.Hammer" },
                onCancel = function(_, reason) cancelReason = reason return true end,
            }))
        end
        advances = advances + 1
        return true, "moving_to_base_storage"
    end
    SC.Logistics.yieldToWork = function(value)
        if not Supervisor.isCurrent(deposit) then return true end
        return Supervisor.cancel(value, "priority_base_work")
    end
    SC.Navigation.peek = function()
        if not Supervisor.isCurrent(deposit) then return nil end
        return { goalSquare = destination, goalAction = "move_to_base_storage",
            actionTokenSerial = deposit.serial }
    end
    SC.Navigation.sustainDecisionApproach = function()
        advances = advances + 1
        return true, "moving_to_base_storage"
    end

    local function tick(snapshot)
        runtime.snapshot = snapshot
        clock = clock + 1000
        return D.update(cook, player, runtime, clock)
    end
    readyJob = { id = "assigned-cleaning", type = "clean", state = "pending", priority = 4 }
    check(tick(quiet()) and workStarts == 1 and starts == 0,
        "a ready assigned camp job still wins before routine shelving starts")
    readyJob = nil
    check(tick(quiet()) and Supervisor.isCurrent(deposit), "a calm cook starts shelving")
    local firstDeposit = deposit
    local attacked = quiet()
    attacked.threatCount, attacked.closeThreatCount, attacked.immediateCount = 1, 1, 1
    attacked.threats, attacked.immediateAttackers = { zombie }, { zombie }
    check(tick(attacked) and not Supervisor.isCurrent(firstDeposit)
        and D.peek(cook).current == "combat" and cancelReason == "survival_priority",
        "an immediate attacker releases the ordinary storage approach for combat")

    check(tick(quiet()) and Supervisor.isCurrent(deposit), "shelving can resume after the attack")
    local secondDeposit = deposit
    local beforeCleaning = advances
    readyJob = { id = "new-cleaning", type = "clean", state = "pending", priority = 4 }
    check(tick(quiet()) and workStarts == 1 and Supervisor.isCurrent(secondDeposit)
        and advances > beforeCleaning,
        "newly pending cleaning does not interrupt an exact storage approach")

    readyJob = { id = "cleaning-with-loans", type = "clean", state = "reserved",
        reservedBy = cook.id, priority = 4 }
    cleaningSettlement = true
    check(tick(quiet()) and workStarts == 2 and not Supervisor.isCurrent(secondDeposit)
        and cancelReason == "priority_base_work",
        "returning borrowed cleaning supplies still takes priority over an exact storage approach")
    readyJob, cleaningSettlement = nil, false

    check(tick(quiet()) and Supervisor.isCurrent(deposit), "calm starts the next exact deposit")
    local activeDeposit, previousStarts, previousAdvances = deposit, starts, advances
    offerShelving = false
    local handled = tick(quiet())
    local stillOwned = Supervisor.isCurrent(activeDeposit)
    offerShelving = true
    tick(quiet())
    check(handled and stillOwned and Supervisor.isCurrent(activeDeposit)
        and starts == previousStarts and advances >= previousAdvances + 2,
        "without runnable camp work, keep moving the exact deposit across a quiet audit and avoid idle takeover")
    Supervisor.cancel(cook, "fixture_reset")
    SC.Commands = oldCommands
end

-- Missing gear keeps the mission leader on its preparation controller through
-- cooldowns instead of yielding to chores; independent danger still preempts.
modules()
local preparing = person("fishing-preparation", 0)
local preparationDescriptor = { waiting = true }
SC.Commands = { effective = function() return order("stay") end }
SC.Expedition.isMember = function() return false end
SC.Expedition.fishingPreparationFor = function(value)
    return value == preparing and preparationDescriptor or nil
end
SC.Expedition.updateFishingPreparation = function(value)
    check(value == preparing, "fishing preparation services its selected leader")
    delegated = "fishing_preparation"
    return true, "fishing_preparation_waiting"
end
SC.Logistics.status = function() return { shouldManage = true } end
local cancelledPreparation = 0
SC.Fishing.cancelPreparation = function(value)
    check(value == preparing, "preemption cancels the selected leader's preparation")
    cancelledPreparation = cancelledPreparation + 1
    return true
end
local preparingRuntime = { snapshot = quiet() }
local handoffAttempts, workCancellations, quietCancellations, packingResets = 0, 0, 0, 0
local quietActive, packingActive = true, true
SC.BaseWork.cancel = function(value, reason)
    check(value == preparing and reason == "expedition_fishing_preparation",
        "the preparation handoff targets its own leader's previous camp receipt")
    handoffAttempts = handoffAttempts + 1
    return handoffAttempts > 1, "haul_cargo_return_pending"
end
SC.NativeActions.cancelWork = function()
    workCancellations = workCancellations + 1
    nativePhase, nativeOwner = "none", nil
    return true
end
SC.Downtime.peek = function() return quietActive and { active = { kind = "sit" } } or nil end
SC.Downtime.cancel = function(value)
    check(value == preparing, "the handoff releases only this leader's ambient activity")
    quietActive, quietCancellations = false, quietCancellations + 1
    return true
end
SC.Logistics.busy = function(value) return value == preparing and packingActive end
SC.Logistics.reset = function(value)
    check(value == preparing, "the handoff releases only this leader's pending packing")
    packingActive, packingResets = false, packingResets + 1
    return true
end
nativePhase, nativeOwner, nativeName = "active", "work", "chop_tree"
clock = clock + 1000
local handoffWaiting, handoffReason = D.update(preparing, player, preparingRuntime, clock)
check(handoffWaiting and handoffReason == "haul_cargo_return_pending"
    and delegated == nil and handoffAttempts == 1 and workCancellations == 0
    and quietCancellations == 0 and packingResets == 0,
    "an unresolved prior cargo receipt waits before any fishing pickup or native cancellation")
for _ = 1, 3 do
    clock = clock + 1000
    local handled, reason = D.update(preparing, player, preparingRuntime, clock)
    check(handled and reason == "fishing_preparation_waiting"
        and D.peek(preparing).current == "fishing_preparation"
        and delegated == "fishing_preparation" and cancelledPreparation == 0,
        "waiting for fishing gear retains priority over routine inventory work")
end
check(handoffAttempts == 2 and workCancellations == 1
    and quietCancellations == 1 and packingResets == 1,
    "verified handoff settles once and never cancels later fishing preparation poses")
local originalDue = SC.GameplayUtil.isDue
SC.GameplayUtil.isDue = function(_, key, interval)
    if key == "decision_fishing_preparation" then
        check(interval == 250, "fishing preparation uses the normal fishing decision cadence")
        return false
    end
    return true
end
SC.Navigation.sustainDecisionApproach = function(value, kind)
    check(value == preparing and kind == "fishing_preparation",
        "the retained storage approach belongs to fishing preparation")
    return true, "fishing_storage_approach_sustained"
end
clock = clock + 100
local sustained, sustainedReason = D.update(preparing, player, preparingRuntime, clock)
check(sustained and sustainedReason == "fishing_storage_approach_sustained"
    and handoffAttempts == 2,
    "native storage movement stays alive between preparation controller polls")
SC.GameplayUtil.isDue, SC.Navigation.sustainDecisionApproach = originalDue, nil
preparingRuntime.snapshot.threatCount, preparingRuntime.snapshot.immediateCount = 1, 1
clock = clock + 1000
check(D.update(preparing, player, preparingRuntime, clock) == true
    and D.peek(preparing).current == "combat" and cancelledPreparation == 1,
    "combat releases fishing preparation before its own controller runs")
preparingRuntime.snapshot = quiet()
clock = clock + 1000
check(D.update(preparing, player, preparingRuntime, clock) == true
    and D.peek(preparing).current == "fishing_preparation",
    "fishing preparation resumes after the independent danger clears")
nativePhase, nativeOwner, nativeName = "active", "visual", "loot_container"
clock = clock + 1000
check(D.update(preparing, player, preparingRuntime, clock) == true
    and D.peek(preparing).current == "activity" and cancelledPreparation == 1,
    "an owned gear pickup pose keeps its native activity until completion")
preparingRuntime.snapshot.threatCount, preparingRuntime.snapshot.immediateCount = 1, 1
clock = clock + 1000
check(D.update(preparing, player, preparingRuntime, clock) == true
    and D.peek(preparing).current == "combat" and cancelledPreparation == 2,
    "combat releases preparation even after a native pose temporarily owns the decision")
preparationDescriptor = { waiting = true }
clock = clock + 1000
check(D.update(preparing, player, preparingRuntime, clock) == true
    and D.peek(preparing).current == "combat" and handoffAttempts == 2,
    "a new preparation never settles old chores ahead of immediate survival")
preparingRuntime.snapshot = quiet()
clock = clock + 1000
check(D.update(preparing, player, preparingRuntime, clock) == true
    and D.peek(preparing).current == "fishing_preparation" and handoffAttempts == 3,
    "a new preparation descriptor gets its own handoff after danger clears")

do
    modules()
    local carrier = person("fuel-staging", 0)
    local staging = { scout = { phase = "walking_to_car" } }
    SC.Commands = { effective = function() return order("stay") end }
    local expedition = SC.Expedition
    expedition.current = function() return staging end
    expedition.isMember = function(value) return value == carrier end
    for _, method in ipairs({ "isFollower", "routeWaypointActiveFor", "routeWaypointFor", "searchOrderFor" }) do
        expedition[method] = function() end
    end
    expedition.fuelRequestFor = function() return {} end
    expedition.updateFuel = record("load_pickup")
    SC.BaseAlert.voiced = function() return true end
    SC.Combat.update = function() return false, "no_credible_target" end
    local runtime = { snapshot = quiet() }
    runtime.snapshot.threatCount = 1
    clock = clock + 1000
    D.update(carrier, player, runtime, clock)
    check(delegated ~= "downtime" and delegated ~= "load_pickup",
        "a fuel carrier holds its staging assignment when zombies pause cargo work")
    runtime.snapshot = quiet()
    clock = clock + 1000
    check(D.update(carrier, player, runtime, clock) == true and delegated == "load_pickup",
        "the fuel carrier resumes its pickup handoff once the local danger clears")
    SC.Combat.update = record("combat")
    runtime.snapshot.threatCount, runtime.snapshot.immediateCount = 1, 1
    clock = clock + 1000
    check(D.update(carrier, player, runtime, clock) == true and delegated == "combat",
        "immediate danger still preempts fuel work")
end

do
    modules()
    local scout = person("scout-return", 0)
    local waypoint = { x = 8, y = 0, z = 0 }
    local expedition = SC.Expedition
    expedition.current = function() return { scout = { phase = "inbound" } } end
    expedition.isMember = function(value) return value == scout end
    expedition.routeWaypointFor = function() return waypoint end
    expedition.routeWaypointActiveFor = function() return true end
    for _, method in ipairs({ "isFollower", "searchOrderFor" }) do
        expedition[method] = function() end
    end
    SC.Commands = { effective = function() return order("stay") end }
    SC.BaseAlert.voiced = function() return true end
    SC.Combat.update = function() return false, "scout_return_clear" end
    local runtime = { snapshot = quiet() }
    runtime.snapshot.threatCount, runtime.snapshot.immediateCount = 1, 1
    clock = clock + 1000
    check(D.update(scout, player, runtime, clock) and delegated == "navigation"
        and D.peek(scout).current == "tactical",
        "a scout's checked exit resumes its current straight return leg")
    SC.Combat.update = record("combat")
    clock = clock + 1000
    check(D.update(scout, player, runtime, clock) and delegated == "combat",
        "a fresh close attack preempts the scout's resumed movement")
end

do
    modules()
    local climber = person("native-climber", 0)
    SC.Expedition.isMember = function() return false end
    local oldSenses, oldTraversal = SC.Senses, SC.NativeTraversalActions
    local scans, polls, handbacks = 0, 0, 0
    function climber:isCompanionVerticalClimbProtected() return self.climbProtected end
    SC.Senses = { refreshImmediate = function(_, _, snapshot)
        scans = scans + 1
        return snapshot
    end }
    SC.NativeTraversalActions = { poll = function(value)
        check(value == climber, "only the protected climb receipt is observed")
        polls = polls + 1
    end }
    SC.Commands = {
        effective = function() return order("stay") end,
        updatePendingOrder = function() handbacks = handbacks + 1 end,
    }
    SC.BaseAlert.voiced = function() return true end
    local runtime = { snapshot = quiet() }
    runtime.snapshot.threatCount, runtime.snapshot.immediateCount = 1, 1
    climber.climbProtected = true
    clock = clock + 1000
    local held, reason = D.update(climber, player, runtime, clock)
    check(held and reason == "native_climb_in_progress" and delegated == nil
        and scans == 1 and polls == 1 and handbacks == 0,
        "the native climb retains movement while threat observations and the receipt continue")
    climber.climbProtected = false
    clock = clock + 1000
    check(D.update(climber, player, runtime, clock) and delegated == "combat"
        and scans == 2 and polls == 1 and handbacks == 1,
        "grounded companions resume pending orders and immediate combat")
    SC.Senses, SC.NativeTraversalActions = oldSenses, oldTraversal
end

-- Drive the complete update/fallback loop as well: a chore that has no
-- concrete action must not leave the actor stuck on that failed decision.
modules()
local following = person("fallback-follow", 0)
local followCommands = order()
SC.Commands = { effective = function() return followCommands end }
SC.Expedition.isMember = function() return false end
SC.Needs.assess = function() return { hungry = true, hunger = 0.6 } end
SC.Needs.update = function() return false, "food_unavailable" end
local followRuntime = { snapshot = quiet() }
for _ = 1, 3 do
    clock = clock + 1000
    check(D.update(following, player, followRuntime, clock) == true
        and D.peek(following).current == "follow" and delegated == "stop",
        "a failed food search releases selection to Follow on each fresh decision")
end
modules()
local resident = person("fallback-base", 0)
SC.Commands = { effective = function() return order("base_duty") end }
SC.Expedition.isMember = function() return false end
SC.BaseWork.update = function() return false, "no_actionable_job" end
local baseRuntime = { snapshot = quiet() }
check(D.update(resident, player, baseRuntime, clock) == true
    and D.peek(resident).current == "downtime" and delegated == "downtime",
    "base work with no actionable job releases selection to ordinary downtime")

-- A closing production receipt wins routine sorting, while overload, danger
-- and a newer explicit player order retain their ordinary priority.
for _, mode in ipairs({ "routine", "weapon", "overload", "danger", "follow" }) do
    modules()
    SC.Production = { settlementFor = function() return { id = "closing" } end }
    local snapshot, commands = quiet(), order(mode == "follow" and "follow" or "base_duty")
    if mode == "danger" then snapshot.threatCount, snapshot.immediateCount = 1, 1 end
    SC.Logistics.status = function()
        return { shouldManage = mode ~= "follow", overloaded = mode == "overload",
            weaponReady = mode == "weapon" }
    end
    local candidates = D._evaluateForTests(actor, player, snapshot, commands,
        healthy(), {}, {}, clock)
    local selected = D._selectWithHysteresisForTests({}, candidates, clock)
    local expected = (mode == "routine" or mode == "weapon") and "base_work"
        or mode == "overload" and "logistics" or mode == "danger" and "combat" or "follow"
    check(selected and selected.kind == expected,
        "production settlement arbitration respects " .. mode)
end
modules()

-- Borrowed cleaning supplies must settle before optional loadout searches;
-- true overload, injuries, threats and a new player order still preempt them.
for _, mode in ipairs({ "routine", "weapon", "overload", "danger", "close", "alarm", "medical", "follow" }) do
    modules()
    SC.BaseWork.cleaningSettlement = function() return true end
    local snapshot, assessment = quiet(), healthy()
    local commands = order(mode == "follow" and "follow" or "base_duty")
    if mode == "danger" then snapshot.threatCount, snapshot.immediateCount = 1, 1 end
    if mode == "close" then snapshot.threatCount, snapshot.closeThreatCount = 1, 1 end
    if mode == "alarm" then
        SC.BaseAlert = { directiveFor = function() return { mode = "respond", score = 70 } end }
    end
    if mode == "medical" then assessment.bleedingCount = 1 end
    SC.Logistics.status = function()
        return { shouldManage = mode ~= "follow" and mode ~= "alarm", overloaded = mode == "overload",
            weaponReady = mode == "weapon" }
    end
    local candidates = D._evaluateForTests(actor, player, snapshot, commands,
        assessment, {}, {}, clock)
    local selected = D._selectWithHysteresisForTests({}, candidates, clock)
    local expected = (mode == "routine" or mode == "weapon") and "base_work"
        or mode == "overload" and "logistics" or (mode == "danger" or mode == "close") and "combat"
        or mode == "alarm" and "base_alert" or mode == "medical" and "medical" or "follow"
    check(selected and selected.kind == expected,
        "cleaning settlement arbitration respects " .. mode .. ": " .. tostring(selected and selected.kind))
    SC.BaseAlert = nil
end
modules()

local function hold(snapshot, assessment, needs, commands, state)
    return D._holdOwnedActivityOrPacingForTests(actor, player, snapshot or quiet(),
        assessment or healthy(), needs or {}, commands or order(), state or {}, clock, {})
end

-- A seated driver retains control under foot combat contacts, while its
-- personal health/needs emergencies still request a safe stop.
check(D._ownerNeedsImmediatePreemptionForTests("drive", { immediateCount = 1 },
        healthy(), {}, order()) == false
    and D._ownerNeedsImmediatePreemptionForTests("drive", quiet(),
        { bleedingCount = 1 }, {}, order()) == true
    and D._ownerNeedsImmediatePreemptionForTests("drive", quiet(),
        healthy(), { emergency = true }, order()) == true,
    "driving ownership distinguishes nearby foot combat from a driver's own emergency")

-- Native meal actions have no supervisor token. Their own hunger/thirst is
-- the reason to finish, never a fresh reason to cancel them every decision beat.
for _, kind in ipairs({ "eat", "drink" }) do
    modules()
    nativePhase, nativeOwner, nativeName = "active", "needs", kind
    local before = interrupted
    for _ = 1, 5 do
        local held = hold(nil, nil, { active = true, emergency = true, hunger = 0.9, thirst = 0.9 })
        check(held == true and nativePhase == "active", "emergency " .. kind .. " keeps its native owner")
    end
    check(interrupted == before, "emergency " .. kind .. " is not cancelled by its own need")
end

-- Each independent emergency must still release the meal for its controller.
for _, cause in ipairs({ "attack", "human", "bleeding", "retreat", "faction", "night_defense" }) do
    modules()
    nativePhase, nativeOwner, nativeName = "active", "needs", "drink"
    local snapshot, assessment, commands = quiet(), healthy(), order()
    if cause == "attack" then snapshot.immediateCount = 1
    elseif cause == "human" then snapshot.humanThreat = { visible = true }
    elseif cause == "bleeding" then assessment.bleedingCount = 1
    elseif cause == "retreat" then commands.order = "retreat"
    elseif cause == "night_defense" then
        commands.recruited = false
        SC.FactionBehavior.intentFor = function() return { mode = "bandit_night_defend" } end
    else
        commands.recruited = false
        SC.FactionBehavior.intentFor = function() return { mode = "hostile" } end
    end
    check(hold(snapshot, assessment, { active = true, emergency = true }, commands) == false
        and nativePhase == "none", cause .. " interrupts an emergency meal")
end

-- A contact cannot cancel a meal only for that meal to win selection again.
-- A fall-back is independent camp danger and must still get the resident out.
for _, level in ipairs({ "contact", "fall_back" }) do
    modules()
    nativePhase, nativeOwner, nativeName = "active", "needs", "eat"
    SC.BaseAlert.preempts = function() return true end
    SC.BaseAlert.directiveFor = function()
        return { mode = level == "fall_back" and "fall_back" or "watch", level = level,
            score = level == "fall_back" and 96 or 66 }
    end
    local held = hold(nil, nil, { active = true, hunger = 0.6 }, order("base_duty"))
    check(level == "contact" and held == true and nativePhase == "active"
        or level == "fall_back" and held == false and nativePhase == "none",
        level .. " alarm respects meal urgency and evacuation precedence")
end

-- A medical owner likewise retains the wound urgency it is already treating.
modules()
nativePhase, nativeOwner, nativeName = "active", "medical", "bandage"
check(hold(nil, { health = 40, bleedingCount = 2 }, {}) == true
    and nativePhase == "active", "native medical ownership ignores its own bleeding urgency")

-- Medical's actual native child is usually reported as "visual". The live
-- supervisor parent remains authoritative until it releases that child.
modules()
local medical = assert(Supervisor.begin(actor, {
    owner = "medical", action = "bandage", phase = "animating",
    priority = Supervisor.Priority.COMBAT_RESCUE, ignoreRetry = true,
    onCancel = function() nativePhase, nativeOwner = "none", nil return true end,
}))
nativePhase, nativeOwner, nativeName = "active", "visual", "bandage"
check(hold(nil, { health = 40, bleedingCount = 2 }, {}) == true
        and Supervisor.isCurrent(medical) and nativePhase == "active",
    "a medical parent protects its generic visual child from its own wound urgency")
local medicalDanger = quiet()
medicalDanger.immediateCount = 1
check(hold(medicalDanger, { health = 40, bleedingCount = 2 }, {}) == false
        and not Supervisor.isCurrent(medical) and nativePhase == "none",
    "independent danger still releases both the medical parent and its visual child")

-- A cleaning job uses Downtime as its controller. Its own assigned job must
-- not cancel it as though an unrelated chore had arrived during a casual sit.
modules()
local cleaningPolls = 0
SC.Downtime.peek = function() return { active = { kind = "clean_base" } } end
SC.Downtime.update = function() cleaningPolls = cleaningPolls + 1 return true, "cleaning" end
SC.BaseLife.jobFor = function() return { id = "clean", type = "clean" } end
local cleaning = assert(Supervisor.begin(actor, {
    owner = "downtime", action = "clean_base", priority = Supervisor.Priority.WORK,
    metadata = { commandSerial = 1 }, onCancel = function() return true end, ignoreRetry = true,
}))
check(hold(nil, nil, nil, order("base_duty")) == true and cleaningPolls == 1
    and Supervisor.isCurrent(cleaning), "the cleaning controller is polled without cancelling its own job")
local danger = quiet()
danger.immediateCount = 1
check(hold(danger, nil, nil, order("base_duty")) == false
    and not Supervisor.isCurrent(cleaning), "real danger releases cleaning ownership")

-- A non-cancellable commit queues survival, then releases it when its receipt
-- finishes. It cannot make an urgent decision disappear indefinitely.
modules()
local state = {}
local committing = assert(Supervisor.begin(actor, {
    owner = "work", action = "transfer", priority = Supervisor.Priority.WORK,
    phase = "committing", interruptible = false, ignoreRetry = true,
}))
check(hold(danger, nil, nil, order(), state) == true
    and Supervisor.urgentStatus(actor).state == "queued", "a protected transfer queues urgent reassessment")
-- Commit verification is exercised by the real supervisor, not a fake owner.
committing.commitEntered, committing.committed = true, true
check(Supervisor.transition(committing, "verifying") == true
    and Supervisor.complete(committing, "verified", { verified = true }) == true,
    "the transfer produces a verified terminal receipt")
check(Supervisor.urgentStatus(actor).state == "dispatched" and state.current == "urgent"
    and hold(danger, nil, nil, order(), state) == false,
    "fresh survival selection is released immediately after the commit")

Supervisor.reset(actor)
modules()
local followResumePolls=0
local pause=assert(Supervisor.begin(actor,{owner="downtime",action="sit",
    priority=Supervisor.Priority.WORK,metadata={commandSerial=1},ignoreRetry=true,
    onCancel=function() return true end}))
SC.Downtime.resumeFollow=function(value)
    followResumePolls=followResumePolls+1
    return Supervisor.cancel(value,"leader_moving",nil,false)
end
check(hold(nil,nil,nil,order("follow"))==false and followResumePolls==1 and not Supervisor.isCurrent(pause),
    "leader movement releases seated ownership before arbitration so follow can run in the same decision")
modules()
do
    local commands = order("follow")
    commands.scavenge = true
    SC.Needs.refillDue = function() return true end
    local oldMoving = player.isMoving
    local moving, samples = true, 0
    function player:isMoving()
        samples = samples + 1
        return moving
    end
    local candidates = D._evaluateForTests(actor, player, quiet(), commands,
        healthy(), {}, {}, clock)
    local scavenging = false
    for _, candidate in ipairs(candidates) do
        if candidate.kind == "scavenge" then scavenging = true end
    end
    check(not scavenging,
        "a blocked Follow cannot fall back to a fresh loot search while the leader moves")
    check(samples == 1, "moving leader is sampled once even when several follow actions are evaluated")
    moving = false
    clock = clock + 1
    D._evaluateForTests(actor, player, quiet(), commands, healthy(), {}, {}, clock)
    samples = 0
    clock = clock + 1
    candidates = D._evaluateForTests(actor, player, quiet(), commands, healthy(), {}, {}, clock)
    local refill = false
    for _, candidate in ipairs(candidates) do
        if candidate.kind == "scavenge" then scavenging = true end
        if candidate.kind == "water_refill" then refill = true end
    end
    check(scavenging and refill, "looting and refilling remain available beside a settled leader")
    check(samples == 1, "settled leader is sampled once and refreshed on each decision")
    player.isMoving = oldMoving
end
-- Active missions own cargo; even overload or an old field-return cleanup
-- cannot replace their route with a home-storage search.
for _, mode in ipairs({"overload","cleanup","harvest","gift","weapon","shelving"}) do
    modules()
    SC.Logistics.status=function() return {shouldManage=true,overloaded=mode=="overload",
        fieldReturnCleanup=mode=="cleanup",fieldReturnCargo=mode=="harvest",
        giftPending=mode=="gift",weaponReady=mode=="weapon",surplus={shelveOnly=true}} end
    local commands=order("move_to")
    commands.expeditionMember,commands.expeditionMoving,commands.tacticalTarget=true,true,player
    local candidates=D._evaluateForTests(actor,player,quiet(),commands,healthy(),{},{},clock)
    for _,candidate in ipairs(candidates) do check(candidate.kind~="logistics","trip defers home logistics: "..mode) end
end
for _,case in ipairs({{},{carried=true},{active=true},{emergency=true},{peeDue=true}}) do
    modules()
    SC.Needs.routineAllowed=function() return false end
    SC.Needs.carriedSuppliesAvailable=function() return case.carried==true end
    local commands=order("move_to")
    commands.expeditionMember,commands.expeditionMoving,commands.tacticalTarget=true,true,player
    local needs={hungry=true,hunger=0.7,active=case.active,emergency=case.emergency,peeDue=case.peeDue}
    local candidates=D._evaluateForTests(actor,player,quiet(),commands,healthy(),needs,{},clock)
    local admitted=false
    for _,candidate in ipairs(candidates) do if candidate.kind=="needs" then admitted=true end end
    check(admitted==(case.active==true or case.emergency==true or case.peeDue==true),
        "moving trip defers routine carried consumption and retains active survival/bathroom handling")
end
do
    modules()
    local oldFactions, oldParty, oldSupervisor = SC.Factions, SC.BanditRaidParty, SC.ActionSupervisor
    local camp, member = {}, {}
    local assigned = true
    SC.Factions = { affiliation = function(candidate)
        if candidate == actor then return { group = camp, member = member } end
    end }
    SC.BanditRaidParty = { intentFor = function(group, subject)
        if assigned and group == camp and subject == member then
            return { mode = "bandit_night_party", priority = 70 }
        end
    end }
    local defending = false
    SC.FactionBehavior.intentFor = function(_, _, snapshot)
        if defending then
            return { mode = "bandit_night_defend", priority = 110, humanThreat = { actor = player, visible = true } }
        end
        return snapshot.threatCount > 0 and { mode = "zombie_defense", priority = 18 }
            or SC.BanditRaidParty.intentFor(camp, member)
    end
    local commands = order("idle")
    commands.recruited = false
    local function candidate(kind, needs, snapshot)
        for _, item in ipairs(D._evaluateForTests(actor, player, snapshot or quiet(),
            commands, healthy(), needs, {}, clock)) do
            if item.kind == kind then return item end
        end
    end
    local thirsty = { thirsty = true, thirst = 0.53, active = true }
    check(not candidate("needs", thirsty) and candidate("faction", thirsty),
        "exact night party defers routine thirst without raising the raid score")
    local emergency = { thirsty = true, thirst = 0.90, emergency = true, active = true }
    check(candidate("needs", emergency) and candidate("needs", { peeDue = true, peeOverdue = true }),
        "night party preserves critical thirst and overdue bladder needs")
    local zombies = quiet()
    zombies.threatCount, zombies.immediateCount = 1, 1
    check(candidate("combat", thirsty, zombies), "night party preserves defensive combat")
    defending = true
    local fight = candidate("faction", thirsty)
    check(fight and fight.emergency == true and fight.safetyTier == D.SafetyTier.SURVIVAL,
        "a struck scout or raider defending itself is a survival fight like any bandit fight")
    defending = false
    assigned = false
    check(candidate("needs", thirsty), "ordinary faction actors still consider routine needs")
    assigned, SC.ActionSupervisor = true, nil
    nativePhase, nativeOwner, nativeName = "active", "needs", "drink"
    local interruptions = interrupted
    check(not D._holdOwnedActivityOrPacingForTests(actor, player, quiet(), healthy(),
        thirsty, commands, {}, clock, {}) and interrupted == interruptions + 1,
        "exact night party releases an already active routine drink")
    nativePhase, nativeOwner, nativeName = "active", "needs", "drink"
    interruptions = interrupted
    check(D._holdOwnedActivityOrPacingForTests(actor, player, quiet(), healthy(),
        emergency, commands, {}, clock, {}) and interrupted == interruptions,
        "critical drink keeps its native owner during a raid")
    SC.Factions, SC.BanditRaidParty, SC.ActionSupervisor = oldFactions, oldParty, oldSupervisor
    modules()
end
SC.Needs.update=function(_,_,_,options)
    check(options.expeditionTravel==true and type(options.commands)=="table",
        "needs receives the mission's travel and command context")
    return true,"carried_consumption"
end
local tripOrder=order("move_to");tripOrder.expeditionMoving=true
check(D._delegateForTests({kind="needs"},actor,player,{},tripOrder,quiet(),{}),"trip needs delegates normally")
modules()
local departing=person("departing-transfer",0)
local departingOrder=order("move_to")
departingOrder.expeditionMember,departingOrder.expeditionMoving,departingOrder.tacticalTarget=true,true,player
SC.Commands={effective=function() return departingOrder end}
SC.Expedition.isMember=function() return false end
local transferPending,transferUpdates=true,0
SC.Logistics.busy=function(value) return value==departing and transferPending end
SC.Logistics.yieldToWork=function() return false,"logistics_transfer_in_progress" end
SC.Logistics.update=function(value)
    check(value==departing,"departure polls only its own in-flight transfer")
    transferUpdates=transferUpdates+1;transferPending=false
    return true,"transfer_committed"
end
clock=clock+1000
local settled,settleReason=D.update(departing,player,{snapshot=quiet()},clock)
check(settled and settleReason=="transfer_committed" and transferUpdates==1
    and D.peek(departing).currentKey=="expedition_transfer_settling",
    "walking departure finishes an inherited exact transfer instead of stranding its owner")
-- Boarding is an implicit withdrawal order, including from a previously
-- selected indoor target; doctrine and target hysteresis must not trap it.
modules()
local car, playerInCar = {x=2,y=0,z=0}, true
SC.Vehicle={assignmentFor=function() return {seat=1} end,isStationary=function() return true end}
function actor:getVehicle() return nil end
function player:getVehicle() return playerInCar and car or nil end
local remote = quiet()
remote.threatCount,remote.closeThreatCount,remote.pressure=3,2,4
remote.threats={{actor=person("indoor-zombie",6),safeBarrier=true,distanceSq=36}}
local boardingCommands=order("follow")
boardingCommands.combatDoctrine="weapons_free"
local function boardingChoice(snapshot,commands,assessment,needs)
    local candidates=D._evaluateForTests(actor,player,snapshot or remote,
        commands or boardingCommands,assessment or healthy(),needs or {},{},clock)
    return D._selectWithHysteresisForTests({current="combat",currentKey="combat",selectedAt=clock},candidates,clock)
end
local chosen=boardingChoice()
check(chosen and chosen.key=="follow:board_vehicle" and chosen.safetyTier==D.SafetyTier.TACTICAL,
    "player boarding outranks aggressive distant/indoor combat and its hysteresis")
for _,failure in ipairs({"full","entry_busy","moving","far","floor","unknown","error"}) do
    SC.Vehicle.assignmentFor=function()
        if failure=="full" then return nil,"vehicle_capacity_wait" end
        if failure=="entry_busy" then return nil,"vehicle_entry_seat_wait" end
        if failure=="error" then error("vehicle adapter unavailable") end
        return {seat=1}
    end
    SC.Vehicle.isStationary=failure~="unknown" and function() return failure~="moving" end or nil
    car.x=failure=="far" and 30 or 2;car.z=failure=="floor" and 1 or 0
    check(boardingChoice().kind=="combat","unavailable boarding retains zombie defence: "..failure)
    remote.humanThreat={actor=person("distant-bandit",20),visible=true,external="bandits2"}
    check(boardingChoice().kind=="combat","unavailable boarding retains human defence: "..failure)
    remote.humanThreat=nil
end
car.x,car.z=2,0
SC.Vehicle={assignmentFor=function() return {seat=1} end,isStationary=function() return true end}
for _,mode in ipairs({"contact","surrounded","bleeding","critical","needs","optout","stay","convoy","expedition"}) do
    local snapshot,commands,assessment,needs=quiet(),order("follow"),healthy(),{}
    snapshot.threatCount=1;commands.combatDoctrine="weapons_free"
    if mode=="contact" then snapshot.immediateCount=1
    elseif mode=="surrounded" then snapshot.encircled=true
    elseif mode=="bleeding" then assessment.bleedingCount=1
    elseif mode=="critical" then assessment.critical=true
    elseif mode=="needs" then needs.emergency=true
    elseif mode=="optout" then commands.rideWithPlayer=false
    elseif mode=="stay" then commands.order="stay"
    elseif mode=="convoy" then commands.followCarSqlId=42
    elseif mode=="expedition" then commands.expeditionMember=true end
    local selection=boardingChoice(snapshot,commands,assessment,needs)
    check(selection and selection.key~="follow:board_vehicle","boarding preserves "..mode.." policy")
end
remote.humanThreat={actor=person("distant-bandit",20),visible=true,external="bandits2"}
check(boardingChoice().key=="follow:board_vehicle","a distant visible gunman cannot prolong an aggressive pursuit")
remote.humanThreat.actor.x=1
check(boardingChoice().key~="follow:board_vehicle","a human in striking range retains contact defence")
remote.humanThreat=nil
playerInCar=false
check(boardingChoice().kind=="combat","leaving the car restores ordinary combat selection without a stale withdrawal flag")
playerInCar=true
local routeMode,withdrawals,doorReady,seatActions=nil,0,false,0
SC.Combat.disengage=function() withdrawals=withdrawals+1;return true end
SC.Vehicle={
    assignmentFor=function() return {seat=1} end,
    isStationary=function() return true end,
    beginBoarding=function() return {supervisorToken={}} end,
    preflightBoard=function() if doorReady then return {seat=1} end return nil,"companion is not at the passenger door" end,
    boardingSquares=function() return {{x=4,y=0,z=0}},1 end,
    failTransaction=function() error("valid boarding must not fail") end,
}
SC.Navigation.requestAny=function(_,_,mode) routeMode=mode;return true,"path_searching" end
local boarded=D._delegateForTests(chosen,actor,player,{},boardingCommands,remote,{})
check(boarded and routeMode=="run" and withdrawals==1,"withdrawal approaches even a nearby passenger door at a run")
doorReady=true
local oldMove=SC.GameplayUtil.move
SC.GameplayUtil.move=function(_,_,intent)
    check(intent.action=="board_vehicle" and intent.allowVirtualSeat==false,
        "withdrawal boards through the real validated passenger-door transaction")
    seatActions=seatActions+1;return true
end
check(D._delegateForTests(chosen,actor,player,{},boardingCommands,remote,{}) and seatActions==1,
    "the arrived follower advances to physical boarding")
SC.GameplayUtil.move=oldMove
SC.Vehicle.isStationary=function() return false,"vehicle is moving" end
local movingHandled,movingReason=D._delegateForTests(chosen,actor,player,{},boardingCommands,remote,{})
check(movingHandled and movingReason=="waiting_for_vehicle_to_stop" and seatActions==1,
    "withdrawal never forces a seat in a moving car")
SC.Vehicle.isStationary=function() return true end
Supervisor.reset(actor)
local combatOwner=assert(Supervisor.begin(actor,{owner="combat",action="aim",priority=Supervisor.Priority.WORK,
    onCancel=function() return true end,ignoreRetry=true}))
hold(remote,healthy(),{},boardingCommands)
check(not Supervisor.isCurrent(combatOwner),"boarding releases a noncommitted combat owner")
local vehicleOwner=assert(Supervisor.begin(actor,{owner="vehicle",action="board",priority=Supervisor.Priority.WORK,
    onCancel=function() return true end,ignoreRetry=true}))
hold(remote,healthy(),{},boardingCommands)
check(Supervisor.isCurrent(vehicleOwner),"distant pressure cannot cancel the live boarding owner")
local contact=quiet();contact.threatCount=1;contact.immediateCount=1
hold(contact,healthy(),{},boardingCommands)
check(not Supervisor.isCurrent(vehicleOwner),"new contact interrupts boarding for defence")
Supervisor.reset(actor)
modules()
for _,allowed in ipairs({false,true}) do
    SC.Needs.routineAllowed=function() return allowed end
    SC.Needs.refillDue=function() return true end
    local choices=D._evaluateForTests(actor,player,quiet(),order("follow"),healthy(),
        {hungry=true,hunger=.76},{},clock)
    local meal,refill=false,false
    for _,entry in ipairs(choices) do
        meal=meal or entry.kind=="needs";refill=refill or entry.kind=="water_refill"
    end
    check(meal==allowed and refill==allowed,"routine meals and refills share the stopped-leader policy")
end
modules()
local pausedFollower=person("routine-pause-owner",0)
SC.Commands={effective=function() return order("follow") end}
SC.Expedition.isMember=function() return false end
SC.Needs.assess=function() return {active=true,hungry=true,hunger=.76} end
SC.Needs.routineAllowed=function() return false end
local paused=0
SC.Needs.pauseRoutine=function(value)
    check(value==pausedFollower,"movement cancellation keeps exact actor identity")
    paused=paused+1;nativePhase="none"
    return true
end
nativePhase,nativeOwner,nativeName="active","needs","eat"
local pausedRuntime={snapshot=quiet()}
check(D.update(pausedFollower,player,pausedRuntime,clock) and paused==1
    and D.peek(pausedFollower).current~="activity",
    "movement reaches needs cancellation before the native activity ownership gate")
local priorNavigation,finalIntent=SC.Navigation,nil
SC.Navigation={request=function(_,_,_,intent) finalIntent=intent return true,"walking" end}
local finalActor=person("home-final-approach",13)
local finalCommand=order("move_to")
finalCommand.tacticalTarget={x=0,y=0,z=0}
finalCommand.expeditionHomeApproach=true
check(D._doTacticalForTests(finalActor,player,{},finalCommand,quiet(),{})
    and finalIntent.arrivalDistance==0.35 and finalIntent.requireSameSquare==true
    and finalIntent.expeditionHomeApproach==true,
    "home final approach requires physical entry at the exact camp waypoint")
finalCommand.expeditionHomeApproach=false
check(D._doTacticalForTests(finalActor,player,{},finalCommand,quiet(),{})
    and finalIntent.arrivalDistance==nil and finalIntent.requireSameSquare==false
    and finalIntent.expeditionHomeApproach==false,
    "ordinary ordered movement retains its existing arrival policy")
SC.Navigation=priorNavigation
do
    local navigation = SC.Navigation
    local actorForEntry = person("supply-search-leader", 13)
    local command = order("move_to")
    command.tacticalTarget = {x=10,y=0,z=0}
    command.expeditionEntryTargets = {command.tacticalTarget}
    command.expeditionEntryPortal = true
    command.expeditionEntryFrom = {x=11,y=0,z=0}
    local entryIntent
    SC.Navigation = {requestAny=function(_,targets,mode,intent)
        check(targets == command.expeditionEntryTargets and mode == "walk",
            "supply entry offers the selected landing on foot")
        entryIntent = intent
        return true,"path_searching"
    end}
    check(D._doTacticalForTests(actorForEntry,player,{},command,quiet(),{})
        and entryIntent and entryIntent.preferVerifiedPath == true
        and entryIntent.expeditionEntryFrom == command.expeditionEntryFrom
        and not entryIntent.doorBashAsLastResort
        and entryIntent.requireSameSquare == true,
        "supply entry preserves the chosen crossing and its exact exterior square")
    SC.Navigation = navigation
end
SC.Navigation={request=function(_,_,_,intent) finalIntent=intent return true,'walking' end}
local shelterCommand=order('stay');shelterCommand.anchor={x=0,y=0,z=0};shelterCommand.handoverShelter=true
local edgeActor=person('outside-shelter',-.21)
local shelterChoices=D._evaluateForTests(edgeActor,player,quiet(),shelterCommand,healthy(),{},{},clock)
local entering=false;for _,candidate in ipairs(shelterChoices) do entering=entering or candidate.kind=='tactical' end
check(entering,'shelter entry stays eligible even inside the ordinary Stay distance of the outdoor tile corner')
check(D._doTacticalForTests(finalActor,player,{},shelterCommand,quiet(),{})
    and finalIntent.action=='handover_shelter' and finalIntent.arrivalDistance==.35 and finalIntent.requireSameSquare==true,
    'a stranded follower must enter the indoor tile instead of stopping outside the Stay anchor')
local priorRescue,shelterResults=SC.HandoverRescue,0
SC.HandoverRescue={navigationResult=function(actor,point,handled,reason)
    shelterResults=shelterResults+1
    check(actor==finalActor and point==shelterCommand.anchor and handled==false
        and reason=='path_blocked:door_locked','rescue receives the exact failed actor, anchor and navigation outcome')
end}
SC.Navigation.request=function() return false,'path_blocked:door_locked' end
local accepted,reason=D._doTacticalForTests(finalActor,player,{},shelterCommand,quiet(),{})
check(not accepted and reason=='path_blocked:door_locked' and shelterResults==1,
    'tactical shelter movement reports failure to rescue without changing its returned result')
shelterCommand.handoverShelter=false
D._doTacticalForTests(finalActor,player,{},shelterCommand,quiet(),{})
check(shelterResults==1,'ordinary Stay routes never reject a rescue shelter')
local priorLoadedSquare=SC.GameplayUtil.loadedSquare
local loaded,requests,streamResults=false,0,{}
SC.GameplayUtil.loadedSquare=function(point) return loaded and point or nil end
SC.Navigation.request=function() requests=requests+1 return true,'walking' end
SC.HandoverRescue.navigationResult=function(value,point,handled,status)
    streamResults[#streamResults+1]={actor=value,target=point,handled=handled,reason=status}
end
shelterCommand.handoverShelter=true
accepted,reason=D._doTacticalForTests(finalActor,player,{},shelterCommand,quiet(),{})
check(accepted and reason=='shelter_unloaded' and requests==0 and #streamResults==1
    and streamResults[1].target==shelterCommand.anchor and streamResults[1].handled==true,
    'a saved shelter whose chunk is unavailable reports a handled streaming wait without dispatching navigation')
loaded=true
accepted,reason=D._doTacticalForTests(finalActor,player,{},shelterCommand,quiet(),{})
check(accepted and reason=='walking' and requests==1 and #streamResults==2
    and streamResults[2].target==shelterCommand.anchor and shelterCommand.order=='stay',
    'loading the saved shelter resumes the same tactical route')
SC.GameplayUtil.loadedSquare=priorLoadedSquare

do
    modules()
    local anchor = { x = 0, y = 0, z = 0 }
    actor.x, actor.y = 0.5, 0.5
    local sameTile, originalSquareOf = true, SC.GameplayUtil.squareOf
    local originalDistance = SC.GameplayUtil.distance
    SC.GameplayUtil.squareOf = function(value)
        if value == actor and sameTile then return anchor end
        return originalSquareOf(value)
    end
    SC.GameplayUtil.distance = function(first, second)
        return math.sqrt((first.x - second.x)^2 + (first.y - second.y)^2)
    end
    local commands = order("stay")
    commands.anchor = anchor
    local function hasTactical()
        local rows = D._evaluateForTests(actor, player, quiet(), commands, healthy(), {}, {}, clock)
        for _, row in ipairs(rows) do if row.kind == "tactical" then return true end end
        return false
    end
    check(not hasTactical(), "a centered Stay companion already on its exact anchor can idle")
    sameTile = false
    check(hasTactical(), "a Stay companion outside its anchor still gets a return candidate")
    SC.GameplayUtil.squareOf, SC.GameplayUtil.distance = originalSquareOf, originalDistance
    actor.x, actor.y = 0, 0
end
SC.HandoverRescue=priorRescue
SC.Navigation=priorNavigation
-- A refused work cancellation must leave the active downtime receipt intact.
do
    modules()
    SC.Expedition.isMember = function() return false end
    local companion = person("work-before-downtime", 0)
    local commands = order()
    local runtime = { snapshot = quiet() }
    SC.Commands = { effective = function() return commands end }
    clock = clock + 1000
    check(D.update(companion, player, runtime, clock), "set up the companion decision state")
    local state = D.peek(companion)
    state.current, state.workAction = "downtime", { kind = "dismantle" }
    local calls, allowWorkCancel = {}, false
    SC.NativeActions.cancelWork = function(value, reason)
        assert(value == companion and reason == "work_preempted")
        calls[#calls + 1] = "work"
        return allowWorkCancel, "busy"
    end
    SC.Downtime.peek = function(value)
        assert(value == companion)
        return { active = { kind = "sit" } }
    end
    SC.Downtime.cancel = function(value, reason)
        assert(value == companion and reason == "decision_preempted")
        calls[#calls + 1] = "downtime"
        return true
    end
    clock = clock + 1000
    local handled, reason = D.update(companion, player, runtime, clock)
    check(handled == false and reason == "work_cancel_failed:busy"
        and table.concat(calls, ",") == "work", "refused work cancel leaves downtime active")
    calls, allowWorkCancel = {}, true
    clock = clock + 1000
    check(D.update(companion, player, runtime, clock) and table.concat(calls, ",") == "work,downtime",
        "work cancellation runs before downtime cancellation")
end
-- Leaving any of these activities reports a refusal and still runs Follow.
do
    local originalPrint, stop = print, SC.GameplayUtil.stop
    local cases = {
        {"field_work", "FieldWork", "interrupt", "leave-field-work"},
        {"fishing", "Fishing", "cancel", "leave-fishing", "fishing_preempted"},
        {"fishing_preparation", "Fishing", "cancelPreparation", "leave-fishing-preparation",
            "fishing_preparation_preempted"},
        {"water_refill", "Needs", "cancelRefill", "leave-water-refill", "water_refill_deferred"},
        {"medical", "Medical", "cancel", "leave-travel-rescue", "travel_rescue_deferred"},
    }
    for _, case in ipairs(cases) do
        local previous, module, method, label, reason = unpack(case)
        local acceptedReason
        for _, outcome in ipairs({"accepted", "refused", "threw"}) do
            modules()
            local companion = person("cleanup-" .. label .. "-" .. outcome, 0)
            local commands, runtime = order(), {snapshot = quiet()}
            SC.Commands = {effective = function() return commands end}
            SC.Expedition.isMember = function() return false end
            clock = clock + 1000
            check(D.update(companion, player, runtime, clock), "set up " .. label .. " decision")
            D.peek(companion).current = previous
            if module == "Medical" then
                SC.Medical.peek = function() return {patient = player} end
                SC.Medical.travelRescueEligible = function() return false end
            end
            local trace, messages = {}, {}
            SC[module][method] = function(...)
                local owner, why = ...
                check(select("#", ...) == (reason and 2 or 1) and owner == companion and why == reason,
                    label .. " preserves its exact cleanup arguments")
                trace[#trace + 1] = "cleanup"
                if outcome == "threw" then error("cleanup_exception", 0) end
                if outcome == "refused" then return false, "cleanup_still_owned" end
                return true
            end
            SC.GameplayUtil.stop = function(...)
                trace[#trace + 1] = "follow"
                return stop(...)
            end
            print = function(message)
                if string.find(message, "[LivingFellows][cleanup]", 1, true) then
                    messages[#messages + 1] = message
                    trace[#trace + 1] = "log"
                end
            end
            clock = clock + 61000
            local called, handled, why = pcall(D.update, companion, player, runtime, clock)
            print, SC.GameplayUtil.stop = originalPrint, stop

            if outcome == "accepted" then
                acceptedReason = why
                check(called and handled == true and D.peek(companion).current == "follow"
                    and #messages == 0 and table.concat(trace, ",") == "cleanup,follow",
                    label .. " accepted cleanup is silent and runs before Follow")
            else
                if outcome == "threw" then
                    check(not called and table.concat(trace, ",") == "cleanup,log",
                        label .. " still propagates thrown errors before Follow")
                else
                    check(called and handled == true and why == acceptedReason
                        and D.peek(companion).current == "follow",
                        label .. " refusal leaves the same Follow result")
                end
                local failure = outcome == "threw" and tostring(handled) or "cleanup_still_owned"
                check(#messages == 1
                    and messages[1] == "[LivingFellows][cleanup] decision " .. label .. " failed: " .. failure,
                    label .. " emits the cleanup diagnostic")
                if outcome == "refused" then
                    check(table.concat(trace, ",") == "cleanup,log,follow",
                        label .. " logs the refusal before Follow runs")
                end
            end
        end
    end
end
-- A companion can switch away from a mission action when Expedition is missing.
for _, previous in ipairs({"expedition_force_entry", "expedition_forage"}) do
    modules()
    SC.Expedition.isMember = function() return false end
    local companion = person("missing-expedition-" .. previous, 0)
    local commands = order("follow")
    local runtime = { snapshot = quiet() }
    SC.Commands = { effective = function() return commands end }
    clock = clock + 1000
    check(D.update(companion, player, runtime, clock), "set up the companion decision state")
    local state = D.peek(companion)
    state.current, state.currentKey = previous, previous
    SC.Expedition = nil
    clock = clock + 1000
    local called, handled = pcall(D.update, companion, player, runtime, clock)
    check(called and handled == true and state.current == "follow",
        "the companion resumes Follow after " .. previous .. " when Expedition is missing")
end
SC_TEST_REPORT = "DECISION_ARBITRATION_PASS checks=" .. checks .. " kinds=" .. #rows
