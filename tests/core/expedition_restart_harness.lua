-- SPDX-License-Identifier: MIT
-- Exercise a resumed mission with a saved casualty and a pending distant team.
local SC = LivingFellows
local expedition = SC.Expedition
local mapNotes = SC.ExpeditionNotes
SC.ExpeditionNotes = nil
local renderHook, restorePolls = nil, 0
local postRenderEvent = {
    Add = function(callback) renderHook = callback end,
    Remove = function(callback)
        if renderHook == callback then renderHook = nil end
    end,
}
Events = { OnPostRender = postRenderEvent }
SC.GameplayUtil = {
    nameOf = function(actor) return actor.name or "Companion" end,
    position = function(actor) return actor.x, actor.y, actor:getZ() end,
    canSee = function() return false end,
}
local departures = { returns = {} }
SC.Lifecycle.on("trip.returned", "event-return-fixture", function(event)
    departures.returns[#departures.returns + 1] = { event = event, stillActive = expedition.current() ~= nil }
end)
local function homecomingCount()
    local count = 0
    for _, speech in ipairs(departures) do
        if speech.topic == "expedition.homecoming" then count = count + 1 end
    end
    return count
end
SC.Dialogue = {
    say = function(actor, topic)
        departures[#departures + 1] = { actor = actor, topic = topic }
        return true
    end,
}
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "expedition restart check " .. tostring(checks) .. ": " .. message)
end

-- This fixture already reaches Kahlua's outer local limit.
function SC_TEST_CHECK_SEARCH_PROJECTION(actor, expected, label, showBaseline)
    local function oldSearchProjection(candidate)
        return expedition.testSearchFor(candidate), expedition.testSearchTargetFor(candidate),
            expedition.testSearchCategoryFor(candidate), expedition.testSearchMissionIdFor(candidate),
            expedition.searchSiteFor(candidate), expedition.searchSiteRadiusFor(candidate)
    end
    local eligibility = expedition.testSearchFor
    local calls = 0
    expedition.testSearchFor = function(candidate)
        calls = calls + 1
        check(candidate == actor, label .. " checks the same exact actor")
        return eligibility(candidate)
    end
    local baseline = ""
    if showBaseline and not expedition.searchOrderFor then
        oldSearchProjection(actor)
        local encounterCalls = calls
        calls = 0
        expedition.testSearchFor(actor)
        oldSearchProjection(actor)
        baseline = " (old Decision=" .. tostring(calls)
            .. ", Encounter=" .. tostring(encounterCalls) .. ")"
        check(calls == 7 and encounterCalls == 6,
            "the exact parent has seven Decision and six Encounter checks per eligible projection")
        calls = 0
    end
    local project = expedition.searchOrderFor or oldSearchProjection
    local eligible, target, category, mission, site, radius = project(actor)
    expedition.testSearchFor = eligibility
    check(calls == 1, label .. " evaluates eligibility exactly once, calls=" .. tostring(calls)
        .. baseline)
    local oldEligible, oldTarget, oldCategory, oldMission, oldSite, oldRadius =
        oldSearchProjection(actor)
    check(eligible == expected and eligible == oldEligible,
        label .. " preserves eligibility")
    check(target == oldTarget and category == oldCategory and mission == oldMission
            and radius == oldRadius,
        label .. " preserves target identity, category, mission and radius")
    check(site == nil and oldSite == nil or site and oldSite
            and site.x == oldSite.x and site.y == oldSite.y and site.z == oldSite.z
            and site.buildingId == oldSite.buildingId,
        label .. " preserves the site's coordinates and building identity")
    if not eligible then
        check(target == nil and category == nil and mission == nil and site == nil and radius == nil,
            label .. " leaves all five optional fields empty")
    end
    return target, category, mission, site, radius
end

check(SC.ExpeditionPrototype == expedition, "the legacy namespace aliases the expedition controller")
check(expedition.stageTestWaypoint == expedition.stageRouteWaypoint
        and expedition.clearTestWaypoint == expedition.clearRouteWaypoint
        and expedition.testWaypointActiveFor == expedition.routeWaypointActiveFor
        and expedition.testWaypointFor == expedition.routeWaypointFor
        and expedition.noteTestWaypointArrived == expedition.noteRouteWaypointArrived,
    "all legacy waypoint methods alias the current expedition controller methods")
local savedSection
for _, definition in ipairs(SC.SaveSections.definitions()) do
    if definition.field == "expedition" then savedSection = definition break end
end
check(savedSection and savedSection.owner == expedition and savedSection.ownerKey == "Expedition"
        and savedSection.depth == 12 and savedSection.entries == 32768,
    "the expedition module publishes the same persisted field and limits")

local function actorAt(x, y)
    local actor = { x = x, y = y }
    function actor:isDead() return self.dead == true end
    function actor:isCorpseReady() return self.corpseReady == true end
    function actor:getX() return self.x end
    function actor:getY() return self.y end
    function actor:getZ() return 0 end
    return actor
end

local player = actorAt(20, 20)
local leader = actorAt(21, 20)
local follower = actorAt(100, 100)
local slot1
local actors = { beta = leader, gamma = follower }
local actorRuntimes = { beta = {}, gamma = {} }
local uiDestroyed = false
local released = false
local teardownCounts = { ui = 0, persist = 0, release = 0 }
local zoomRestores = 0
SCBridge = {
    restoreExpeditionZoom = function()
        zoomRestores = zoomRestores + 1
        return true
    end,
}
local promotions = 0
local lastPromotionSlot
local coldStarts = 0
local cold = actorAt(6400, 6400)
local reserve = actorAt(23, 20)

SC.Registry = {
    byId = function(id)
        local actor = actors[id]
        return actor and { actor = actor, runtime = actorRuntimes[id] } or nil
    end,
    isActive = function(actor, id) return actors[id] == actor end,
}
function getSpecificPlayer(index)
    if index == 0 then return player end
    if index == 1 then return slot1 end
    return nil
end
function destroyPlayerData(actor)
    check(actor == leader or actor == follower or actor == reserve,
        "only the mission leader owns the second view UI")
    uiDestroyed = true
    teardownCounts.ui = teardownCounts.ui + 1
end
SCSplitScreenProbe = {
    pollPrimaryViewRestore = function()
        check(slot1 == nil and zoomRestores > 0,
            "native render follow-up runs after release and zoom restoration")
        restorePolls = restorePolls + 1
        return "applied"
    end,
    promote = function(actor, slotSqlId)
        promotions = promotions + 1
        lastPromotionSlot = slotSqlId
        if slotSqlId and slotSqlId >= 2 then actor.sqlId = slotSqlId end
        slot1 = actor
        return actor
    end,
    isLeader = function(actor) return slot1 == actor end,
    isColdProbe = function(actor) return actor == cold and slot1 == cold end,
    startColdCompanionProbe = function(x, y, z, sqlId)
        check(x == 6400 and y == 6400 and z == 0 and sqlId == 2,
            "automatic bootstrap uses the saved leader tile and slot identity")
        coldStarts = coldStarts + 1
        return cold
    end,
    replaceColdProbeWithRestoredLeader = function(actor, sqlId)
        check(slot1 == cold and actor == leader and sqlId == 2,
            "only the exact restored leader can replace the cold loader")
        actor.sqlId = sqlId
        slot1 = actor
        return true
    end,
    leaderSqlId = function() return slot1 and slot1.sqlId or -1 end,
    persistJoinedLeaderSlotForReuse = function()
        check(slot1 == leader or slot1 == follower or slot1 == reserve,
            "only a joined expedition leader may persist the native slot")
        slot1.sqlId = slot1.sqlId or 2
        teardownCounts.persist = teardownCounts.persist + 1
        return slot1.sqlId
    end,
    persistDeadLeaderSlotForReuse = function()
        check(slot1 == leader and leader:isDead(),
            "only the dead mission leader may persist the native slot")
        return slot1.sqlId
    end,
    canReleaseJoinedLeader = function() return true end,
    releaseJoinedLeader = function()
        check(slot1 == leader or slot1 == follower or slot1 == reserve,
            "release targets the current expedition leader")
        slot1 = nil
        released = true
        teardownCounts.release = teardownCounts.release + 1
        return true
    end,
    releaseDeadLeader = function()
        check(slot1 == leader and leader:isDead(),
            "all-dead release targets the native dead slot")
        slot1 = nil
        return true
    end,
    stageDeadCorpseChunk = function(actor)
        check(actor and actor:isDead(), "all-dead release stages each native corpse")
        return true
    end,
    releaseForWorldExit = function()
        check(slot1 == reserve and not reserve:isDead(),
            "world exit unloads only the live expedition slot")
        slot1 = nil
        released = true
        return true
    end,
}

local descriptor = {
    schema = 1,
    roster = { "alpha", "beta", "gamma" },
    survivors = { "beta", "gamma" },
    leaderId = "beta",
    radioSession = "saved-session",
    radioSequence = 7,
    slotSqlId = 2,
}
do
    local records = { { id = "beta", actor = leader } }
    local starts = {
        function() return expedition.start(records) end,
        function() return expedition.start(records, { kind = "scout" }) end,
        function() return expedition.startAtPlace(records, "80:20:86:25", "scout", {}) end,
        function() return expedition.startAtPlace(records, "80:20:86:25", "search", {}) end,
        function() return expedition.startAtFishingBank(records, "test-bank", {}) end,
        function() return expedition.startWoodCollection(records, {}) end,
        function() return expedition.startFuelCollection(records, {}) end,
        function() return expedition.startTrapLine(records, "set", "test-forest", {}) end,
        function() return expedition.startTrapLine(records, "check", nil, {}) end,
        function() return expedition.startHome(records, { kind = "home" }) end,
    }
    check(not expedition.hasCamp(), "missing camp service cannot permit a new trip")
    SC.BaseLife = { active = function() return nil end }
    check(not expedition.hasCamp(), "camp is absent at the new-departure boundary")
    for _, start in ipairs(starts) do
        local accepted, reason = start()
        check(not accepted and reason == "expedition_camp_required",
            "every new expedition entry rejects missing camp before preparation")
    end
    check(expedition.current() == nil and slot1 == nil and promotions == 0,
        "missing camp neither creates a mission nor claims the companion view")
end
-- Legacy saved expeditions still restore before a camp is established.
local restored = expedition.restore(descriptor)
check(restored == true, "saved mission descriptor is accepted")
do
    local promote, previousClock = SCSplitScreenProbe.promote, SC.GameplayUtil.nowMs
    local restoreClock, refusals = 100, 0
    SC.GameplayUtil.nowMs = function() return restoreClock end
    SCSplitScreenProbe.promote = function()
        refusals = refusals + 1
        error("local-player slots are not ready for leader promotion")
    end
    check(select(2, expedition.pulse()) == "expedition_restart_view_unavailable",
        "an older bridge refusal leaves the saved expedition recoverable")
    for index = 1, 60 do
        restoreClock = 100 + index * 16
        expedition.pulse()
    end
    check(refusals == 1 and slot1 == nil and expedition.export().slotSqlId == 2,
        "an older bridge refusal is paced and retains the same saved mission")
    SCSplitScreenProbe.promotionBlocker = function()
        return "companion_promotion_player_count"
    end
    restoreClock = 1100
    check(select(2, expedition.pulse()) == "expedition_restart_view_unavailable"
        and refusals == 1 and expedition.current().technicalIssue.detail == "companion_promotion_player_count",
        "native readiness reports the precise blocker without calling promotion")
    SCSplitScreenProbe.promote = promote
    check(SC.ViewSession.rememberSlotSqlId(17), "fixture has a stale shared reusable slot")
    SCSplitScreenProbe.promotionBlocker = function(actor, id)
        check(actor == leader, "only the exact restored actor is considered")
        return id ~= 2 and "companion_promotion_saved_identity" or nil
    end
    restoreClock = 2100
    check(expedition.pulse() and lastPromotionSlot == 2 and SC.ViewSession.slotSqlId() == 2,
        "restore uses the exact saved slot after a stale shared identity is refused")
    SCSplitScreenProbe.promotionBlocker = nil
    SC.GameplayUtil.nowMs = previousClock
end
local resumed, reason
check(slot1 == leader and not expedition.current().restoring,
    "the saved living leader reacquires slot 1")
local observed = expedition.describeForPlayer(nil)
check(observed.leaderName == "beta" and #observed.members == 3
        and observed.members[1].visible == false
        and observed.members[1].x == nil
        and observed.members[1].health == nil
        and observed.phase == nil and observed.destination == nil,
    "the public mission view contains roster identity but no remote state")
check(#departures == 0, "restoring a mission must not replay its departure line")
check(expedition.restartBootstrapCandidate() == nil,
    "an active restored leader never requests a second restart loader")
check(expedition.followDistanceFor(follower) == 2
        and expedition.followDistanceFor(leader) == nil,
    "only expedition followers inherit the temporary close travel spacing")
local policyMission = expedition.current()
policyMission.scout = { phase = "searching" }
function leader:getCurrentSquare()
    return { getRoom = function() return {} end }
end
local hiddenCanSee = SC.GameplayUtil.canSee
SC.GameplayUtil.canSee = function(_, actor) return actor == leader end
local nearbyView = expedition.describeForPlayer(player)
check(nearbyView.leaderVisible == true and nearbyView.visibleMembers == 1
        and nearbyView.observedPhase == "searching"
        and nearbyView.members[2].visible == true,
    "seeing the leader reveals the local expedition phase")
SC.GameplayUtil.canSee = hiddenCanSee
check(expedition.followDistanceFor(follower) == 5,
    "indoor search gives followers room at containers and doors")
policyMission.scout.phase = "inbound"
check(expedition.followDistanceFor(follower) == 2,
    "the return leg resumes close travel spacing")
do
    local container = {}
    check(expedition.stageTestSearch(leader, container, "construction"),
        "the leader can stage the fixed-container probe outside the searching phase")
    local target, category, mission, site, radius =
        SC_TEST_CHECK_SEARCH_PROJECTION(leader, true, "fixed-container leader probe", true)
    check(target == container and category == "construction"
            and mission == nil and site == nil and radius == nil,
        "the leader probe carries the exact container without reporting site search")
    SC_TEST_CHECK_SEARCH_PROJECTION(follower, false, "fixed-container probe excludes escort")
    check(expedition.clearTestSearch(leader), "the leader probe releases cleanly")
end
local caught = { id = "fish-1", modData = { fishing_FishSize = 18 } }
function caught:getModData() return self.modData end
function caught:getFullType() return "Base.SmallmouthBass" end
local fishInventory = { caught }
function leader:getInventory() return fishInventory end
SC.GameplayUtil.inventoryContains = function(inventory, item)
    return inventory == fishInventory and inventory[1] == item
end
SC.GameplayUtil.itemStableId = function(item)
    return item == caught and item.id or nil
end
policyMission.scout = { phase = "searching",
    destination = { x = 100, y = 100, z = 0 },
    search = { request = { category = "fish", quantity = 2 },
        acquisitions = {} } }
check(expedition.testSearchFor(leader) == false
        and expedition.fishingRequestFor(leader).remaining == 2
        and expedition.fishingRequestFor(leader).catchRadius == 27,
    "fishing mission keeps the squad out of container search")
SC_TEST_CHECK_SEARCH_PROJECTION(leader, false, "fishing excludes container search")
do
    local scout = policyMission.scout
    scout.search.request.category = "useful"
    scout.trapLine = { action = "check" }
    SC_TEST_CHECK_SEARCH_PROJECTION(leader, false, "trap line excludes container search")
    scout.trapLine, scout.forage = nil, {}
    SC_TEST_CHECK_SEARCH_PROJECTION(leader, false, "foraging excludes container search")
    scout.forage = nil
    scout.search.request.category = "fish"
end
check(expedition.noteFishCaught(leader, caught, { x = 140, y = 100, z = 0 }) == false,
    "fish from outside the destination search radius do not count")
check(expedition.noteFishCaught(leader, caught, { x = 101, y = 100, z = 0 }) == true
        and expedition.fishingRequestFor(leader).remaining == 1,
    "an exact carried native fish advances the expedition quota")
check(expedition.noteFishCaught(leader, caught, { x = 101, y = 100, z = 0 }) == false,
    "the same caught fish cannot advance the quota twice")
do
    local previousLogistics = SC.Logistics
    local util = SC.GameplayUtil
    local oldWeight, oldRoom, oldAdd, oldContains =
        util.itemWeight, util.containerHasRoom, util.addItem, util.inventoryContains
    local escortPack, packWeight = {}, 1
    function follower:getInventory() return escortPack end
    policyMission.fishingGearEligible = { gamma = true }
    SC.Logistics = {
        audit = function() error("bycatch admission should not classify inventory") end,
        physicalLoadLimit = function(actor) return packWeight, 8, actor:getInventory() end,
    }
    util.itemWeight = function(item) return item.weight end
    util.containerHasRoom = function() return true end
    util.addItem = function(inventory, item) inventory[#inventory + 1] = item return item end
    util.inventoryContains = function(inventory, item)
        for _, carried in ipairs(inventory) do if carried == item then return true end end
        return false
    end
    local source = { x = 101.5, y = 100.5, z = 0 }
    local function pull(actor, weight, reserve)
        local recorded, kept = expedition.noteFishingBycatch(actor, { weight = weight }, source, reserve or 3.08)
        check(recorded, "each native debris pull receives a disposition")
        return kept
    end
    check(not pull(leader, 1), "the weight cap leaves bulky debris behind")
    packWeight = 5
    check(not pull(leader, 0.2), "kept debris reserves space for the next native fish")
    packWeight = 1
    check(pull(leader, 0.2) and not pull(follower, 0.31)
        and pull(follower, 0.3) and not pull(leader, 0),
        "both companions share the half-weight and two-item caps")
    local totals = policyMission.scout.search.fishingBycatch
    check(totals.pulled == 6 and totals.kept == 2 and math.abs(totals.weight - 0.5) < 0.000001
        and #fishInventory == 2 and #escortPack == 1
        and expedition.fishingRequestFor(leader).remaining == 1,
        "bycatch records every pull while the exact fish alone counts toward quota")
    policyMission.scout.search.fishingBycatch = nil
    packWeight = 4.75
    check(pull(follower, 0.25, 3), "bycatch can keep exact physical headroom after reserving the next fish")
    packWeight = 1
    util.containerHasRoom = function() return false end
    check(not pull(follower, 0.25, 3) and #escortPack == 2,
        "the live destination can still reject otherwise admissible bycatch")
    totals = policyMission.scout.search.fishingBycatch
    policyMission.scout.workSafetyHold = { blocked = true }
    check(not expedition.noteFishingBycatch(leader, { weight = 0 }, source, 3.08)
        and expedition.fishingRequestFor(leader) == nil and totals.pulled == 2,
        "the work hold suspends fishing without clearing its bycatch totals")
    policyMission.fishingGearEligible, follower.getInventory = nil, nil
    SC.Logistics = previousLogistics
    util.itemWeight, util.containerHasRoom, util.addItem, util.inventoryContains =
        oldWeight, oldRoom, oldAdd, oldContains
end
policyMission.scout = nil
local exported = expedition.export()
check(#exported.roster == 3 and #exported.survivors == 2
        and exported.leaderId == "beta" and exported.radioSequence == 7
        and exported.slotSqlId == 2,
    "casualty history and surviving roster remain distinct")
local finished, refusal = expedition.finishAtPlayer(player)
check(finished == false and refusal == "return_member_not_assembled",
    "a distant living follower still prevents release")
follower.x, follower.y = 22, 20
do
    local returning = expedition.current()
    local diagnostics = SC.Diagnostics
    local reports = {}
    local beforePersist, beforeUi, beforeRelease = teardownCounts.persist,
        teardownCounts.ui, teardownCounts.release
    check(SC.ViewSession.reset(), "fixture simulates a missing Lua view owner")
    SC.Diagnostics = { report = function(subsystem, actor, message, detail)
        reports[#reports + 1] = { subsystem = subsystem, actor = actor,
            message = message, detail = detail }
    end }
    local refused, why = expedition.finishAtPlayer(player)
    check(refused == false and why == "companion_view_owner_mismatch"
        and expedition.current() == returning and returning.terminal == nil
        and SC.ViewSession.owner() == nil and slot1 == leader
        and renderHook == nil and not uiDestroyed and not released
        and teardownCounts.persist == beforePersist
        and teardownCounts.ui == beforeUi and teardownCounts.release == beforeRelease,
        "missing Lua ownership preserves mission, native slot and UI before any teardown")
    check(#reports == 1 and reports[1].subsystem == "view_restore"
        and reports[1].actor == nil
        and string.find(reports[1].detail, "owner=nil", 1, true),
        "missing-owner refusal retains a concrete diagnostic")
    check(SC.ViewSession.adopt("base_watch", leader, 2),
        "fixture simulates another mode owning the same native leader")
    local beforeZoom = zoomRestores
    SC.Diagnostics.report = function() error("diagnostic fixture failure") end
    refused, why = expedition.finishAtPlayer(player)
    check(refused == false and why == "companion_view_owner_mismatch"
        and expedition.current() == returning and returning.technicalIssue == nil
        and SC.ViewSession.owner() == "base_watch" and slot1 == leader
        and zoomRestores == beforeZoom and renderHook == nil
        and teardownCounts.persist == beforePersist
        and teardownCounts.ui == beforeUi and teardownCounts.release == beforeRelease,
        "wrong-mode ownership is never adopted/reset or torn down even when diagnostics fail")
    SC.Diagnostics = diagnostics
    check(SC.ViewSession.reset() and SC.ViewSession.adopt("expedition", leader, 2),
        "fixture restores the exact expedition owner for a legitimate retry")
end
local beforeFirstReturnZoom = zoomRestores
finished, reason = expedition.finishAtPlayer(player)
check(finished == true and reason == "returned" and uiDestroyed and released,
    "the team returns even though the saved casualty has no actor")
check(zoomRestores == beforeFirstReturnZoom + 1,
    "expedition view release restores the previous slot-1 auto-zoom setting")
check(renderHook ~= nil and restorePolls == 0,
    "expedition release waits for a completed primary render")
renderHook()
check(renderHook == nil and restorePolls == 1,
    "expedition post-render recovery finishes once and detaches")
check(homecomingCount() == 0,
    "a mission with a lost roster member has no all-survived homecoming line")
check(expedition.current() == nil, "completed mission relinquishes ownership")
local idle = expedition.export()
check(idle ~= nil and idle.schema == 2 and idle.state == "idle"
        and idle.slotSqlId == 2,
    "a completed mission durably reserves its native slot identity")
local invalid, invalidReason = expedition.restore({
    schema = 2, state = "idle", slotSqlId = 1,
})
check(invalid == false and invalidReason == "saved idle expedition slot is invalid",
    "a corrupted idle descriptor cannot claim the primary player's row")
restored = expedition.restore(idle)
check(restored == true and expedition.current() == nil,
    "a reload restores the idle slot without inventing an active mission")
fractionalIdle = { schema = 2, state = "idle", slotSqlId = 2,
    debrief = { kind = "scout",
        destination = { x = 80, y = 20, z = 0 },
        returnPoint = { x = 20, y = 20, z = 0 },
        abandonedCarAt = { x = 102.2, y = 102.6, z = 0 } } }
check(expedition.restore(fractionalIdle)
        and expedition.lastDebrief().abandonedCarAt.x == 102.2,
    "fractional abandoned-car marker does not invalidate the idle slot")
fractionalIdle.debrief = { kind = "search",
    destination = { x = 80, y = 20, z = 0 },
    returnPoint = { x = 20, y = 20, z = 0 },
    request = { category = "construction", quantity = 2 },
    acquisitions = {}, returnedIds = {}, endReason = "radio_return",
    inventoryComplete = true,
    abandonedCarAt = { x = 102.2, y = 102.6, z = 0 } }
check(expedition.restore(fractionalIdle)
        and expedition.lastDebrief().abandonedCarAt.y == 102.6,
    "fractional abandoned-car marker also restores a Search debrief")
-- Generic fixtures stub camp presence and exercise the legacy rendezvous
-- path. Dedicated camp tests below provide an identity and arrival area.
SC.BaseLife = { active = function() return {} end }
check(expedition.hasCamp(), "a configured camp opens the new-departure boundary")
local started, newMission = expedition.start({
    { id = "gamma", actor = follower },
})
check(started == true and newMission.leader.actor == follower
        and lastPromotionSlot == 2 and follower.sqlId == 2,
    "a different saved companion reuses the dormant slot for a later mission")
check(#departures == 1 and departures[1].actor == follower
        and departures[1].topic == "expedition.departure",
    "a successful mission start makes its leader speak once")
do
    local previousReturns = #departures.returns
    local normalRelease = SCSplitScreenProbe.releaseJoinedLeader
    SCSplitScreenProbe.releaseJoinedLeader = function() return false end
    finished, reason = expedition.finishAtPlayer(player)
    check(finished == false and newMission.technicalIssue.reason == "return_view_release_failed"
            and homecomingCount() == 0 and #departures.returns == previousReturns,
        "a failed native view release cannot speak or publish a return")
    SCSplitScreenProbe.releaseJoinedLeader = normalRelease
    newMission.technicalIssue = nil
    finished, reason = expedition.finishAtPlayer(player)
    check(finished == true and reason == "returned",
        "the second mission releases the same slot cleanly")
    local checkReturn = departures.returns[previousReturns + 1]
    check(#departures.returns == previousReturns + 1 and checkReturn and not checkReturn.stillActive
            and checkReturn.event.trip == newMission.radioSession and checkReturn.event.kind == "scout"
            and checkReturn.event.outcome == "returned" and #checkReturn.event.members == 1
            and checkReturn.event.members[1] == "gamma",
        "a successful return publishes once after native release and mission commit")
    check(homecomingCount() == 1
            and departures[#departures].actor == follower
            and departures[#departures].topic == "expedition.homecoming",
        "an intact squad has exactly one leader homecoming after release")
end

-- The native cold loader may already have handed the view to the saved
-- leader before the mission pulse observes all restored members.
restored = expedition.restore(descriptor)
check(restored == true, "descriptor accepts a saved local-player identity")
slot1 = leader
local beforePromotion = promotions
resumed, reason = expedition.pulse()
check(resumed == true and reason == "expedition_resumed"
        and promotions == beforePromotion,
    "the exact saved leader already in slot 1 resumes without a second promotion")
finished, reason = expedition.finishAtPlayer(player)
check(finished == true and reason == "returned",
    "the resumed preassigned view still completes its return")

actors.beta, actors.gamma = nil, nil
slot1 = nil
uiDestroyed, released = false, false
restored = expedition.restore(descriptor)
check(restored == true, "remote descriptor survives another load")
resumed, reason = expedition.pulse()
check(resumed == false and reason == "expedition_restart_waiting_for_native_team"
        and slot1 == nil,
    "missing distant actors leave the mission paused without a false view")
SC.Persistence = {
    pendingBootstrap = function(id)
        check(id == "beta", "only the saved leader may bootstrap the distant area")
        return { id = id, x = 6400, y = 6400, z = 0 }
    end,
}
local candidate = expedition.restartBootstrapCandidate()
check(candidate ~= nil and candidate.id == "beta"
        and candidate.x == 6400 and candidate.y == 6400
        and candidate.slotSqlId == 2,
    "the paused mission exposes the exact leader's pending native tile")
exported = expedition.export()
check(#exported.survivors == 2 and exported.leaderId == "beta"
        and exported.slotSqlId == 2,
    "a pause save retains every still-pending survivor")

function getWorld()
    return { getCell = function()
        return { getGridSquare = function() return nil end }
    end }
end
SCSplitScreenProbe.lightingTransitionPending = function() return true end
resumed, reason = expedition.pulse()
check(resumed == false and reason == "expedition_restart_lighting_pending"
        and coldStarts == 0 and not expedition.current().bootstrapFailed,
    "a pending lighting transition postpones cold loading without breaking resumption")
SCSplitScreenProbe.lightingTransitionPending = function() return false end
resumed, reason = expedition.pulse()
check(resumed == false and reason == "expedition_restart_waiting_for_native_team"
        and coldStarts == 1 and slot1 == nil,
    "ordinary mission pulse queues one cold loader for the pending remote leader")
resumed, reason = expedition.pulse()
check(resumed == false and coldStarts == 1,
    "a pending native loader is not queued again")
slot1 = cold
actors.beta, actors.gamma = leader, follower
expedition.holdColdHandoffForTest(true)
resumed, reason = expedition.pulse()
check(resumed == false and reason == "expedition_restart_handoff_held_for_test"
        and slot1 == cold and expedition.current().restoring == true,
    "crash probe holds the temporary native slot before leader handoff")
expedition.holdColdHandoffForTest(false)
resumed, reason = expedition.pulse()
check(resumed == true and reason == "expedition_resumed"
        and slot1 == leader and coldStarts == 1,
    "ordinary mission pulse hands the loaded view to the exact restored leader")
check(expedition.current().technicalIssue == nil
        and expedition.current().bootstrapActor == nil,
    "resumption clears the technical pause and temporary loader reference")

leader.dead, follower.dead = true, true
resumed, reason = expedition.pulse()
check(resumed == false and reason == "member_corpse_pending"
        and slot1 == leader and expedition.current() ~= nil,
    "dead team keeps its loaded view until native corpses are ready")
leader.corpseReady, follower.corpseReady = true, true
resumed, reason = expedition.pulse()
check(resumed == true and reason == "all_dead"
        and expedition.current() == nil
        and expedition.lastOutcome() == "all_dead"
        and slot1 == nil,
    "a saved earlier casualty does not block the final native death release")
idle = expedition.export()
check(idle ~= nil and idle.schema == 2 and idle.slotSqlId == 2,
    "an all-dead team retains the released slot for surviving companions")
actors.delta = reserve
local radioHook, attachedRadioHook
Events = { OnDeviceText = {
    Add = function(callback) radioHook = callback; attachedRadioHook = callback end,
    Remove = function(callback)
        check(attachedRadioHook == callback,
            "only the expedition's own radio callback is removed")
        attachedRadioHook = nil
    end,
}, OnPostRender = postRenderEvent }
started, newMission = expedition.start({ { id = "delta", actor = reserve } })
check(started == true and newMission.leader.actor == reserve
        and slot1 == reserve and lastPromotionSlot == 2
        and expedition.lastOutcome() == nil and attachedRadioHook ~= nil,
    "an outside saved companion can start after an all-dead expedition")

local prepared, prepareReason = expedition.prepareReset()
check(prepared == true and slot1 == nil and attachedRadioHook == nil
        and newMission.suspended == true and released and uiDestroyed,
    "world exit releases only its view, UI and callback before actor disposal")
check(renderHook == nil,
    "expedition world exit removes recovery hooks instead of scheduling a render")
check(expedition.prepareReset() == true,
    "retrying world exit does not release the slot twice")
check(expedition.reset() == true and SC.ViewSession.reset() == true
        and expedition.current() == nil and expedition.export() == nil,
    "completed runtime teardown forgets the old-world mission and shared slot")
check(radioHook("stale", "stale", 0, 0, 0, "stale", {}) == nil
        and expedition.radioCommandAuthorized(reserve, "set_move_mode", "walk", player) == false,
    "a late radio callback cannot revive a closed mission")

-- A scout owns its own sequence of short, loaded outdoor legs. The plan is
-- checked before the native slot is promoted, and survives a world reload.
SC.GameplayUtil = {
    position = function(value) return value.x, value.y, 0 end,
    nameOf = function(actor) return actor.name or "Companion" end,
    nowMs = function() return scoutClock end,
    isSquareFree = function() return true end,
    canSee = function() return true end,
    squareKey = function(value)
        return tostring(value.x) .. ":" .. tostring(value.y) .. ":0"
    end,
    call = function(value, method)
        if value == nil or type(value[method]) ~= "function" then
            return nil, false
        end
        return value[method](value), true
    end,
}
scoutClock = 1000
local squareFor
local squareCache = {}
squareFor = function(x, y)
    local key = tostring(x) .. ":" .. tostring(y)
    if squareCache[key] == nil then
        squareCache[key] = {
            x = x, y = y, getRoom = function() return nil end,
        }
    end
    return squareCache[key]
end
function reserve:getCurrentSquare()
    return squareFor(math.floor(self.x), math.floor(self.y))
end
function getWorld()
    return { getCell = function()
        return { getGridSquare = function(_, x, y, z)
            if z == 0 then return squareFor(x, y) end
        end }
    end }
end
SC.Navigation = {
    findPath = function(source, target)
        return { source, squareFor(source.x + 1, source.y), target }
    end,
    beginPathSearch = function(source, target)
        return { source = source, target = target }
    end,
    resumePathSearch = function(job)
        return "complete", SC.Navigation.findPath(job.source, job.target)
    end,
}
SC.Senses = {
    cached = function(actor, runtime)
        for id, registered in pairs(actors) do
            if actor == registered then
                assert(runtime == actorRuntimes[id],
                    "expeditions read the registered decision runtime's perception snapshot")
            end
        end
        return { valid = true, time = scoutClock,
            origin = { square = actor.getCurrentSquare and actor:getCurrentSquare() },
            scannedSquares = 12, scanComplete = true,
            scanDiscoveryComplete = true, scanVisualComplete = true,
            nativeDiscovery = { complete = true, freshComplete = true },
            threats = {} }
    end,
}
function getGameTime()
    return { getWorldAgeHours = function() return worldHour or 431.25 end }
end
SC.Persistence = nil
actorRuntimes.delta = {}
local beforeInvalidPromotion = promotions
local invalidStart = expedition.start({ { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 23, y = 20, z = 0 } })
check(invalidStart == false and promotions == beforeInvalidPromotion,
    "a too-close scout target is rejected before slot promotion")
local invalidScout = {
    schema = 3, roster = { "delta" }, survivors = { "delta" },
    leaderId = "delta", radioSession = "scout-session", radioSequence = 0,
    scout = { phase = "inbound", destination = { x = 80, y = 20, z = 0 },
        returnPoint = { x = 20, y = 20, z = 0 }, legs = -1 },
}
check(expedition.restore(invalidScout) == false,
    "a corrupted saved scout itinerary cannot be resumed")
started, newMission = expedition.start({ { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 80, y = 20, z = 0 } })
check(started == true and newMission.scout.phase == "outbound"
        and newMission.scout.returnPoint.x == 20 and slot1 == reserve,
    "a valid scout saves its departure rally and promotes the actual companion")
expedition.pulse()
check(newMission.routeWaypoint ~= nil and newMission.routeWaypoint.x > reserve.x,
    "scout selects a loaded forward leg without a harness waypoint")
local firstWaypoint = newMission.routeWaypoint
local inFlightSave = expedition.export()
check(inFlightSave.routeWaypoint == nil and inFlightSave.testWaypoint == nil
        and inFlightSave.scout.routeWaypoint == nil and inFlightSave.scout.testWaypoint == nil,
    "the current route waypoint is rebuilt from saved route state")
scoutClock = scoutClock + 13000
expedition.pulse()
check(newMission.routeWaypoint ~= nil
        and (newMission.routeWaypoint.x ~= firstWaypoint.x
            or newMission.routeWaypoint.y ~= firstWaypoint.y)
        and newMission.scout.replans == 1,
    "a stalled scout abandons its target and chooses a different loaded leg")
local recoveredWaypoint = newMission.routeWaypoint
reserve.x, reserve.y = recoveredWaypoint.x, recoveredWaypoint.y
check(expedition.noteRouteWaypointArrived(reserve) == true
        and newMission.scout.replans == 0,
    "a completed leg clears the consecutive stall count")
local scoutSaved = expedition.export()
check(scoutSaved.schema == 3 and scoutSaved.scout.destination.x == 80
        and scoutSaved.scout.phase == "outbound",
    "the unfinished scout route is durably described")
check(expedition.prepareReset() == true and expedition.reset() == true,
    "a planned scout relinquishes its old-world native view")
check(expedition.restore(scoutSaved) == true,
    "the saved scout itinerary is accepted after world reload")
resumed, reason = expedition.pulse()
check(resumed == true and reason == "expedition_resumed"
        and expedition.current().scout.destination.x == 80,
    "the restored scout reacquires its actual leader and destination")
local reachedOut, reachedHome, inboundReloaded = false, false, false
for index = 1, 40 do
    scoutClock = scoutClock + 6000
    expedition.pulse()
    local active = expedition.current()
    if active == nil then reachedHome = true break end
    if active.scout.phase == "observing" then reachedOut = true end
    if active.scout.phase == "inbound" and not inboundReloaded then
        local returnSaved = expedition.export()
        check(returnSaved.schema == 3 and #returnSaved.scout.trail > 1
                and returnSaved.scout.returnIndex >= 1
                and returnSaved.scout.observation.status == "complete"
                and returnSaved.scout.observation.scannedSquares == 12
                and returnSaved.scout.observation.visibleSquares == 9
                and returnSaved.scout.observation.worldHour == 431.25,
            "the observed site and reverse checkpoints are saved during return")
        check(expedition.prepareReset() == true
                and expedition.reset() == true
                and expedition.restore(returnSaved) == true,
            "the return itinerary survives a second world reload")
        resumed, reason = expedition.pulse()
        check(resumed == true and reason == "expedition_resumed"
                and expedition.current().scout.returnIndex
                    == returnSaved.scout.returnIndex,
            "the restored team resumes the same reverse checkpoint")
        inboundReloaded = true
        active = expedition.current()
    end
    local waypoint = active.routeWaypoint
    if waypoint ~= nil then
        reserve.x, reserve.y = waypoint.x, waypoint.y
        check(expedition.noteRouteWaypointArrived(reserve) == true,
            "the native leader completes its current local scout leg")
    end
end
check(reachedOut and inboundReloaded and reachedHome
        and expedition.lastOutcome() == "returned"
        and slot1 == nil,
    "the saved scout visits its goal and automatically releases the view at its original rally"
        .. " out=" .. tostring(reachedOut) .. " home=" .. tostring(reachedHome)
        .. " phase=" .. tostring(expedition.current() and expedition.current().scout.phase)
        .. " position=" .. tostring(reserve.x) .. "," .. tostring(reserve.y)
        .. " outcome=" .. tostring(expedition.lastOutcome()))
local debrief = expedition.lastDebrief()
local idleScout = expedition.export()
check(debrief ~= nil and debrief.observation.status == "complete"
        and idleScout.schema == 2
        and idleScout.debrief.observation.visibleSquares == 9,
    "the joined scout debrief retains only its recorded observation")
check(expedition.reset() == true
        and expedition.restore(idleScout) == true
        and expedition.lastDebrief().observation.visibleSquares == 9,
    "the scout debrief survives an idle-slot reload")

-- A supply trip reuses the same native itinerary, but carries a request and
-- counts only Encounter's verified item receipt for this mission session.
SC.GameplayUtil.itemStableId = function(item)
    return item and item.stableId
end
SC.GameplayUtil.config = function() return 256 end
SC.Logistics = {
    audit = function(actor)
        local items = {}
        for _, item in ipairs(actor.testItems or {}) do
            items[#items + 1] = { item = item }
        end
        return { items = items, capacity = 20, weight = 2, hardRatio = 0.9 }
    end,
}
local beforeInvalidSearchPromotion = promotions
local invalidSearch = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "search", destination = { x = reserve.x + 12, y = 20, z = 0 },
    request = { category = "construction", quantity = 0 },
})
check(invalidSearch == false and promotions == beforeInvalidSearchPromotion,
    "an invalid supply quantity is rejected before native slot promotion")
started, newMission = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "search", destination = { x = reserve.x + 12, y = 20, z = 0 },
    request = { category = "construction", quantity = 1 },
})
check(started == true and newMission.scout.kind == "search"
        and newMission.scout.search.request.quantity == 1,
    "a finite supply request starts with the actual saved companion")
local searchOutbound = expedition.export()
check(searchOutbound.schema == 4 and searchOutbound.scout.kind == "search"
        and searchOutbound.scout.phase == "outbound",
    "the supply itinerary and requested quantity are saved before travel")
check(expedition.prepareReset() == true and expedition.reset() == true
        and expedition.restore(searchOutbound) == true,
    "an outbound supply trip survives world reload")
check(expedition.pulse() == true,
    "the same saved leader reacquires the second view for its supply trip")
local reachedSearch = false
for index = 1, 30 do
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local active = expedition.current()
    if active.scout.phase == "searching" then reachedSearch = true break end
    if active.routeWaypoint then
        reserve.x, reserve.y = active.routeWaypoint.x, active.routeWaypoint.y
        expedition.noteRouteWaypointArrived(reserve)
    end
end
check(reachedSearch and expedition.testSearchFor(reserve)
        and expedition.testSearchCategoryFor(reserve) == "construction"
        and expedition.testSearchMissionIdFor(reserve)
            == expedition.current().radioSession,
    "arrival starts a scoped construction search beside the saved destination")
local searchMissionId = expedition.current().radioSession
check(expedition.noteVerifiedSearchLoot(reserve, {
        verified = true, missionId = "other-mission",
        requestedCategory = "construction", stableId = "lf-item:test-1",
        type = "Base.FiberglassTape", sourceX = 31, sourceY = 20,
        sourceZ = 0,
    }) == false,
    "a verified receipt from a different mission cannot satisfy this request")
local acceptedLoot = expedition.noteVerifiedSearchLoot(reserve, {
    verified = true, missionId = searchMissionId,
    requestedCategory = "construction", stableId = "lf-item:test-1",
    type = "Base.FiberglassTape", sourceX = 31, sourceY = 20,
    sourceZ = 0, sourceObjectIndex = 2,
})
reserve.testItems = { { stableId = "lf-item:test-1" } }
check(acceptedLoot and not expedition.testSearchFor(reserve),
    "one exact requested acquisition closes a one-item search immediately")
expedition.pulse()
local searchInbound = expedition.export()
check(searchInbound.schema == 4
        and searchInbound.scout.phase == "inbound"
        and searchInbound.scout.search.endReason == "quantity_met"
        and #searchInbound.scout.search.acquisitions == 1
        and searchInbound.scout.search.acquisitions[1].sourceObjectIndex == 2,
    "verified cargo and the bounded return decision survive an inbound save")
check(expedition.prepareReset() == true and expedition.reset() == true
        and expedition.restore(searchInbound) == true,
    "the supply return accepts its own saved receipt after reload")
check(expedition.pulse() == true,
    "the restored leader resumes its supply return")
local searchReturned = false
for index = 1, 30 do
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local active = expedition.current()
    if active == nil then searchReturned = true break end
    if active.routeWaypoint then
        reserve.x, reserve.y = active.routeWaypoint.x, active.routeWaypoint.y
        expedition.noteRouteWaypointArrived(reserve)
    end
end
local searchDebrief = expedition.lastDebrief()
check(searchReturned and searchDebrief.kind == "search"
        and searchDebrief.request.quantity == 1
        and #searchDebrief.acquisitions == 1
        and #searchDebrief.returnedIds == 1
        and searchDebrief.returnedIds[1] == "lf-item:test-1"
        and searchDebrief.inventoryComplete == true,
    "the returned result counts the same stable item still carried by the team")
local idleSearch = expedition.export()
check(idleSearch.schema == 2 and idleSearch.debrief.kind == "search"
        and expedition.reset() == true
        and expedition.restore(idleSearch) == true
        and expedition.lastDebrief().returnedIds[1] == "lf-item:test-1",
    "the exact supply result survives an idle-slot reload")

worldHour = 500
started, newMission = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "search", destination = { x = reserve.x + 12, y = 20, z = 0 },
    request = { category = "literature", quantity = 1 },
})
check(started == true,
    "a later supply request may depart with an item from a previous mission")
local emptySearchReached = false
for index = 1, 30 do
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local active = expedition.current()
    if active.scout.phase == "searching" then
        emptySearchReached = true break
    end
    if active.routeWaypoint then
        reserve.x, reserve.y = active.routeWaypoint.x, active.routeWaypoint.y
        expedition.noteRouteWaypointArrived(reserve)
    end
end
check(emptySearchReached and #newMission.scout.search.acquisitions == 0,
    "carried departure stock does not become a search acquisition")
worldHour = 501
expedition.pulse()
check(newMission.scout.phase == "inbound"
        and newMission.scout.search.endReason == "search_deadline",
    "the durable in-world deadline turns an unfilled search home")
local emptySearchReturned = false
for index = 1, 30 do
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local active = expedition.current()
    if active == nil then emptySearchReturned = true break end
    if active.routeWaypoint then
        reserve.x, reserve.y = active.routeWaypoint.x, active.routeWaypoint.y
        expedition.noteRouteWaypointArrived(reserve)
    end
end
local emptyDebrief = expedition.lastDebrief()
check(emptySearchReturned and emptyDebrief.kind == "search"
        and emptyDebrief.endReason == "search_deadline"
        and #emptyDebrief.acquisitions == 0
        and #emptyDebrief.returnedIds == 0,
    "an exhausted time budget reports zero verified acquisitions and returns")

-- The selected whole-trip return time applies during outbound travel too.
-- A search that turns back before reaching its site has no fabricated loot.
reserve.x, reserve.y = 23, 20
worldHour = 600
local beforeBadTimePromotion = promotions
local badTime, badTimeReason = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "scout", destination = { x = 80, y = 20, z = 0 },
    turnHomeAfterHours = 0.1,
})
check(badTime == false and badTimeReason == "invalid_return_time"
        and promotions == beforeBadTimePromotion,
    "an invalid return time is rejected before taking the second player slot")
started, newMission = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "scout", destination = { x = 80, y = 20, z = 0 },
    turnHomeAfterHours = 0.5,
})
check(started and newMission.scout.turnHomeAtHour == 600.5,
    "the scout stores an absolute in-world turn-home time")
expedition.pulse()
check(newMission.routeWaypoint ~= nil and newMission.scout.phase == "outbound",
    "the timed scout begins normal outbound travel")
worldHour = 600.5
scoutClock = scoutClock + 1000
expedition.pulse()
check(newMission.scout.phase == "inbound"
        and newMission.scout.endReason == "return_time_reached"
        and newMission.routeWaypoint == nil,
    "the scout abandons its outbound waypoint when the return time arrives")
local timedScoutSave = expedition.export()
check(timedScoutSave.scout.turnHomeAtHour == 600.5
        and timedScoutSave.scout.endReason == "return_time_reached"
        and expedition.prepareReset() and expedition.reset()
        and expedition.restore(timedScoutSave),
    "the timed scout's return decision survives restart")
check(expedition.pulse() == true, "the timed scout's leader reacquires slot 1")
expedition.pulse()
local timedScoutDebrief = expedition.lastDebrief()
check(expedition.current() == nil and timedScoutDebrief.kind == "scout"
        and timedScoutDebrief.observation == nil
        and timedScoutDebrief.endReason == "return_time_reached",
    "a scout that turned back early reports no invented site observation")

-- A clicked equipped radio must receive an exact leader-side native text
-- acknowledgement before the outbound mission changes to its return trail.
local senderData = {
    getIsTwoWay = function() return true end,
    getIsTurnedOn = function() return true end,
    getHasBattery = function() return true end,
    getPower = function() return 1 end,
    getMicIsMuted = function() return false end,
    isNoTransmit = function() return false end,
    getTransmitRange = function() return 100 end,
    getChannel = function() return 90000 end,
}
local playerInventory, reserveInventory = {}, {}
function player:getInventory() return playerInventory end
function reserve:getInventory() return reserveInventory end
local sender = { container = playerInventory,
    getDeviceData = function() return senderData end }
function sender:getContainer() return self.container end
local receiver = { container = reserveInventory,
    getDeviceData = function() return senderData end }
function receiver:getContainer() return self.container end
function player:getEquipedRadio() return sender end
function player:getPrimaryHandItem() return sender end
function player:getSecondaryHandItem() return nil end
function player:getClothingItem_Back() return nil end
function reserve:getEquipedRadio() return receiver end
function reserve:getPrimaryHandItem() return receiver end
function reserve:getSecondaryHandItem() return nil end
function reserve:getClothingItem_Back() return nil end
SC_TEST_INSTALL_RADIO_HANDSET(player,sender)
SC_TEST_INSTALL_RADIO_HANDSET(reserve,receiver)
SCSplitScreenProbe.isLeaderRadioTextContextActive = function() return true end
SCSplitScreenProbe.sendTestRadioWithLeaderText = function(_x, _y, _channel,
        message, guid, codes)
    radioHook(guid, codes, 0, 0, 0, message, receiver)
end
worldHour = 650
started, newMission = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "scout", destination = { x = 80, y = 20, z = 0 },
    turnHomeAfterHours = 2,
})
check(started == true and newMission.scout.phase == "outbound",
    "radio return probe begins with a moving mission")
expedition.pulse()
sender.container = {}
local packedReturn, packedReason = expedition.sendRadioOrder(player,
    "return_now", "now")
check(packedReturn == false and packedReason == "local_radio_not_equipped"
        and newMission.scout.phase == "outbound",
    "a hand reference to a walkie packed inside a bag cannot send an order")
sender.container = playerInventory
receiver.container = {}
local packedLeaderReturn, packedLeaderReason = expedition.sendRadioOrder(player,
    "return_now", "now")
check(packedLeaderReturn == false and packedLeaderReason == "radio_no_ack"
        and newMission.scout.phase == "outbound",
    "a hand reference to a leader walkie inside a bag cannot acknowledge")
receiver.container = reserveInventory
local radioReturn, radioReason = expedition.sendRadioOrder(player,
    "return_now", "now", nil, sender)
check(radioReturn == true and radioReason == "returning"
        and newMission.scout.phase == "inbound"
        and newMission.scout.endReason == "radio_return"
        and newMission.routeWaypoint == nil,
    "acknowledged radio return abandons the outbound leg immediately")
check(expedition.prepareReset() and expedition.reset(),
    "radio return probe releases its native slot")

worldHour = 700
reserve.name = "Test Leader"
started, newMission = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "search", destination = { x = 80, y = 20, z = 0 },
    request = { category = "medicine", quantity = 2 },
    turnHomeAfterHours = 0.5, doctrine = "stealth",
})
check(started and newMission.scout.turnHomeAtHour == 700.5,
    "a supply trip stores the same whole-trip deadline")
do
receiver.container = {}
local silentReport, silentReason = expedition.sendRadioOrder(player,
    "progress_report", "status")
check(silentReport == false and silentReason == "radio_no_ack"
        and newMission.lastProgressReport == nil,
    "a progress request without the leader's exact radio receipt reveals nothing")
receiver.container = reserveInventory
local heardReport, heardReason = expedition.sendRadioOrder(player,
    "progress_report", "status")
check(heardReport == true and heardReason == "progress_acknowledged"
        and newMission.lastProgressReport.collected == 0,
    "the acknowledged report snapshots the actual searched-item count")
do
    local oldSend=SCSplitScreenProbe.sendTestRadioWithLeaderText
    local oldReport=newMission.lastProgressReport
    local reverseMode, reverseTransmissions="dropped",0
    SCSplitScreenProbe.sendTestRadioWithLeaderText=function(_,_,_,message,guid,codes)
        if codes:sub(1,7)~="REPORT-" then
            local speaker = newMission.leader.name:match("^%S+")
            local caption = 'RADIO ' .. string.char(183) .. ' You: "' .. speaker .. [[, how's it looking out there?"]]
            check(message==caption and guid=="LF-EXP-"..newMission.radioSession and codes:match("^CMD%-%d+$"),
                "the player sees the spoken request while the packet IDs remain in native metadata")
            radioHook(guid,codes,0,0,0,"Different request.",receiver)
            check(not newMission.pendingRadio.received,
                "correct IDs on the exact receiver cannot authorize different spoken text")
            radioHook(guid,codes,0,0,0,message,receiver)
            return
        end
        reverseTransmissions=reverseTransmissions+1
        local speaker = newMission.leader.name:match("^%S+")
        check(message:find("RADIO " .. string.char(183) .. " " .. speaker .. ': "', 1, true) == 1,
            "the native report addresses the operator in the crew leader's voice")
        if reverseMode~="dropped" then
            radioHook(guid,codes,0,0,0,message,reverseMode=="wrong_item" and receiver or sender)
        end
        if reverseMode=="removed_after_receipt" then sender.container={} end
    end
    for _, mode in ipairs({"dropped","wrong_item","removed_after_receipt"}) do
        reverseMode=mode
        local heard,why=expedition.sendRadioOrder(player,"progress_report","status",nil,sender)
        check(not heard and why=="radio_no_return_ack" and newMission.lastProgressReport==oldReport
                and newMission.pendingReport==nil,
            "portable status preserves the last report when its exact return proof fails: "..mode)
        sender.container=playerInventory
    end
    reverseMode="exact"
    local heard,why,message=expedition.sendRadioOrder(player,"progress_report","status",nil,sender)
    check(heard and why=="progress_acknowledged" and type(message)=="string"
            and newMission.lastProgressReport~=oldReport and reverseTransmissions==4,
        "portable status publishes only after the actual selected handset receives the return report")
    local lastReport, reply, clicks = newMission.lastProgressReport, nil, 0
    local oldSound = SC.GameplayUtil.playUISound
    SC.GameplayUtil.playUISound = function(sound)
        check(sound == "LFTerminalClick", "a shared status call gives one local click")
        clicks = clicks + 1
    end
    local function collectReply(okay, reason, text)
        reply = { okay = okay, reason = reason, text = text }
    end
    local accepted, pending = expedition.sendRadioOrder(player, "progress_report", "status", nil, sender, collectReply)
    check(accepted and pending=="radio_report_pending" and clicks==1 and reply==nil and reverseTransmissions==4,
        "shared status receives the outbound call and schedules a separate reply")
    local duplicate, busy = expedition.sendRadioOrder(player, "progress_report", "status", nil, sender, collectReply)
    check(not duplicate and busy=="radio_busy" and clicks==1, "the short pause owns the expedition radio")
    scoutClock=scoutClock+649
    expedition.pulse()
    check(not reply and reverseTransmissions==4 and newMission.lastProgressReport==lastReport,
        "the caller has no fresh report before the reply is due")
    scoutClock=scoutClock+1
    expedition.pulse()
    check(reply and reply.okay and reply.reason=="progress_acknowledged" and reverseTransmissions==5
            and newMission.pendingStatusReply==nil and newMission.lastProgressReport~=lastReport,
        "the ordinary pulse confirms the delayed reply on the exact operator handset")
    lastReport, reply = newMission.lastProgressReport, nil
    check(expedition.sendRadioOrder(player, "progress_report", "status", nil, sender, collectReply),
        "another status call can be queued after the first reply")
    sender.container={}
    scoutClock=scoutClock+650
    expedition.pulse()
    check(reply and not reply.okay and reply.reason=="radio_no_return_ack"
            and reverseTransmissions==5 and newMission.lastProgressReport==lastReport,
        "moving the handset during the pause prevents a reply and keeps the prior report")
    sender.container=playerInventory
    reply = nil
    check(expedition.sendRadioOrder(player, "progress_report", "status", nil, sender, collectReply),
        "the selected radio can call again after moving back")
    local oldChannel = senderData.getChannel
    senderData.getChannel = function() return 96000 end
    scoutClock=scoutClock+650
    expedition.pulse()
    senderData.getChannel=oldChannel
    check(reply and not reply.okay and reply.reason=="radio_no_return_ack"
            and reverseTransmissions==5 and newMission.lastProgressReport==lastReport,
        "retuning during the pause cannot carry a reply over to a different frequency")
    SC.GameplayUtil.playUISound=oldSound
    SCSplitScreenProbe.sendTestRadioWithLeaderText=oldSend
end
do
    local oldEndpoints,oldSend=SC.RadioEndpoints,SCSplitScreenProbe.sendTestRadioWithLeaderText
    local stationReceiver={} local endpoint={item=sender,data=senderData,receiver=stationReceiver}
    SC.RadioEndpoints={carried=oldEndpoints.carried,validate=function(_,value) return value==endpoint end,origin=function() return 5,6,0 end}
    local oldReport=newMission.lastProgressReport
    local heard,why=expedition.sendRadioOrder(player,"progress_report","status",endpoint)
    check(not heard and why=="radio_no_return_ack" and newMission.lastProgressReport==oldReport,
        "a station hears no new progress when the return transmission reaches another receiver")
    SCSplitScreenProbe.sendTestRadioWithLeaderText=function(x,y,channel,message,guid,codes)
        radioHook(guid,codes,0,0,0,message,codes:sub(1,7)=="REPORT-" and stationReceiver or receiver)
    end
    heard,why=expedition.sendRadioOrder(player,"progress_report","status",endpoint)
    check(heard and why=="progress_acknowledged" and newMission.lastProgressReport~=oldReport,
        "station progress requires the exact native return receiver event")
    SC.RadioEndpoints,SCSplitScreenProbe.sendTestRadioWithLeaderText=oldEndpoints,oldSend
end
local originalSearch, originalKind, originalVehicle, originalWood, originalReport =
    newMission.scout.search, newMission.scout.kind, newMission.scout.vehicle,
    SC.ExpeditionWood, newMission.lastProgressReport
local originalTripType = newMission.scout.tripType
newMission.scout.search, newMission.scout.kind = nil, "wood"
newMission.scout.tripType = SC.ExpeditionKinds.byId("wood")
newMission.scout.vehicle = { sqlId = 44 }
newMission.scout.wood = { request = { mode = "count", quantity = 2 },
    acquisitions = { { id = "log-1", memberId = "delta" }, { id = "log-2", memberId = "delta" } },
    sites = { { label = "Forest north" } }, siteIndex = 1 }
SC.ExpeditionWood = { cargoCounts = function(_, _, visibleIds, carId)
    check(visibleIds == nil and carId == 44, "acknowledged wood radio audits the full crew and exact trip trunk")
    return { carried = 0, loaded = 2, complete = true }
end }
check(expedition.sendRadioOrder(player, "progress_report", "status")
        and newMission.lastProgressReport.carried == 2
        and expedition.describeForPlayer(nil).woodProgress.carried == 2,
    "full radio progress includes both exact logs loaded in the car when nobody carries one personally")
newMission.scout.search, newMission.scout.kind, newMission.scout.vehicle, newMission.scout.wood =
    originalSearch, originalKind, originalVehicle, nil
newMission.scout.tripType = originalTripType
SC.ExpeditionWood, newMission.lastProgressReport = originalWood, originalReport
end
observed = expedition.describeForPlayer(nil)
check(observed.leaderName == "Test Leader"
        and observed.kind == "search"
        and observed.turnHomeAtHour == 700.5
        and observed.members[1].name == "Test Leader"
        and observed.members[1].visible == false
        and observed.phase == nil and observed.members[1].x == nil
        and observed.supplyProgress.source == "radio"
        and observed.supplyProgress.collected == 0,
    "known departure details remain visible without live mission progress")
local savedDoctrine = { combatDoctrine = "weapons_free",
    combatMode = "aggressive", holdFire = false }
local missionDoctrine = expedition.effectiveDoctrineFor(reserve, savedDoctrine)
check(newMission.doctrine == "stealth"
        and missionDoctrine.combatDoctrine == "stealth"
        and missionDoctrine.combatMode == "passive"
        and savedDoctrine.combatDoctrine == "weapons_free",
    "mission combat style is effective only while assigned and leaves saved orders intact")
expedition.pulse()
worldHour = 700.5
scoutClock = scoutClock + 1000
expedition.pulse()
local timedSearchSave = expedition.export()
check(timedSearchSave.scout.phase == "inbound"
        and timedSearchSave.progressReport.collected == 0
        and timedSearchSave.progressReport.at == 700
        and timedSearchSave.doctrine == "stealth"
        and timedSearchSave.rosterNames.delta == "Test Leader"
        and timedSearchSave.scout.search.startedHour == nil
        and timedSearchSave.scout.search.endReason == "return_time_reached"
        and expedition.prepareReset() and expedition.reset()
        and expedition.restore(timedSearchSave),
    "a search may turn home before site arrival and restore that itinerary")
check(expedition.current().doctrine == "stealth",
    "mission-only combat doctrine survives restart")
check(expedition.describeForPlayer(nil).supplyProgress.source == "radio"
        and expedition.describeForPlayer(nil).supplyProgress.at == 700,
    "save and load preserve only the last acknowledged progress report")
check(expedition.pulse() == true, "the timed search reacquires its leader")
expedition.pulse()
local timedSearchDebrief = expedition.lastDebrief()
check(expedition.current() == nil and timedSearchDebrief.kind == "search"
        and timedSearchDebrief.endReason == "return_time_reached"
        and #timedSearchDebrief.acquisitions == 0
        and #timedSearchDebrief.returnedIds == 0,
    "the early search return reports zero verified acquisitions")

reserve.x, reserve.y = 23, 20
worldHour = 800
started, newMission = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "scout", destination = { x = 80, y = 20, z = 0 },
    arriveByHour = 801,
})
check(started and newMission.scout.departureHour == 800
        and newMission.scout.arriveByHour == 801,
    "an arrival target records both absolute departure and due times")
expedition.pulse()
local firstTimedLeg = newMission.routeWaypoint
check(firstTimedLeg ~= nil,
    "the arrival target allows the measured outbound route to begin")
reserve.x, reserve.y = firstTimedLeg.x, firstTimedLeg.y
expedition.noteRouteWaypointArrived(reserve)
worldHour = 800.4
scoutClock = scoutClock + 1000
expedition.pulse()
check(newMission.scout.phase == "inbound"
        and newMission.scout.endReason == "arrival_reserve_reached"
        and worldHour < newMission.scout.arriveByHour,
    "measured outbound pace reserves time for the same route home")
local arriveBySave = expedition.export()
check(arriveBySave.scout.departureHour == 800
        and arriveBySave.scout.arriveByHour == 801
        and expedition.prepareReset() and expedition.reset()
        and expedition.restore(arriveBySave),
    "the arrival target and early return decision survive restart")
check(expedition.pulse() == true,
    "the arrival-target leader reacquires its saved view")
local arriveByReturned = false
for index = 1, 30 do
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local active = expedition.current()
    if active == nil then arriveByReturned = true break end
    if active.routeWaypoint then
        reserve.x, reserve.y = active.routeWaypoint.x, active.routeWaypoint.y
        expedition.noteRouteWaypointArrived(reserve)
    end
end
check(arriveByReturned and expedition.lastDebrief().endReason
        == "arrival_reserve_reached"
        and expedition.lastDebrief().observation == nil,
    "the arrival-target scout returns without claiming an unvisited site")

reserve.x, reserve.y = 23, 20
worldHour = 900
started, newMission = expedition.start({ { id = "delta", actor = reserve } }, {
    kind = "search", destination = { x = 80, y = 20, z = 0 },
    request = { category = "medicine", quantity = 1 },
    arriveByHour = 900.5,
})
check(started and newMission.scout.search.startedHour == nil,
    "an arrival-target search departs before opening its site")
expedition.pulse()
worldHour = 900.3
scoutClock = scoutClock + 1000
expedition.pulse()
local earlySearchSave = expedition.export()
check(earlySearchSave.scout.phase == "inbound"
        and earlySearchSave.scout.search.startedHour == nil
        and earlySearchSave.scout.search.endReason == "arrival_reserve_reached"
        and expedition.prepareReset() and expedition.reset()
        and expedition.restore(earlySearchSave),
    "an arrival-target search restores after turning back before site entry")
check(expedition.pulse() == true,
    "the early search's original leader reacquires slot 1")
expedition.pulse()
check(expedition.current() == nil
        and expedition.lastDebrief().endReason == "arrival_reserve_reached"
        and #expedition.lastDebrief().acquisitions == 0,
    "the early search debrief contains no fabricated supply receipts")
worldHour = nil

-- The player-facing place list is a read-only draft. Commit rechecks the
-- current sandbox knowledge pool and the map-derived exterior direction.
reserve.x, reserve.y = 23, 20
local place = { id = "70:10:90:30", label = "Store",
    knowledge = "map_metadata_unconfirmed", street = "Oak St" }
local placeVisible, approachReady = true, true
local siteArrivalReady = false
SC.ExpeditionPlaces = {
    targetableNearby = function(x, y, radius, limit)
        check(x == 20 and y == 20 and radius == 200 and limit == 32,
            "place selection reads the player's bounded nearby area")
        return placeVisible and { place } or {}
    end,
    targetableById = function(x, y, radius, id)
        check(x == reserve.x and y == reserve.y and radius == 200
                and id == place.id,
            "dispatch rechecks the selected footprint near the leader")
        return placeVisible and place or nil,
            placeVisible and nil or "place_no_longer_selectable"
    end,
    plannedApproach = function(candidate, actor)
        check(candidate == place and actor == reserve,
            "the selected leader rechecks the exact place footprint")
        if not approachReady then return nil, "approach_exterior_unavailable" end
        return { x = 80, y = 20, z = 0 }
    end,
    loadedSiteApproach = function(siteId, actor)
        check(siteId == place.id and actor == reserve,
            "the moving leader rechecks the selected building on arrival")
        if not siteArrivalReady then
            return nil, "approach_no_loaded_path"
        end
        return { x = 80, y = 19, z = 0 }
    end,
    visibleSiteSquare = function() return false end,
}
local beforePlaceDraft = promotions
local missingChoices, missingReason = expedition.placeCandidates("missing")
check(missingChoices == nil and missingReason == "leader_unavailable",
    "a stale selected leader cannot silently use the player's target range")
local choices = expedition.placeCandidates()
check(#choices == 1 and choices[1].knowledge == "map_metadata_unconfirmed"
        and promotions == beforePlaceDraft and expedition.current() == nil,
    "listing nearby places neither promotes nor assigns a companion")
placeVisible = false
local placed, placeReason = expedition.startAtPlace(
    { { id = "delta", actor = reserve } }, place.id, "scout")
check(placed == false and placeReason == "place_no_longer_selectable"
        and promotions == beforePlaceDraft,
    "a candidate removed by the current knowledge policy cannot start a trip")
placeVisible, approachReady = true, false
placed, placeReason = expedition.startAtPlace(
    { { id = "delta", actor = reserve } }, place.id, "scout")
check(placed == false and placeReason == "approach_exterior_unavailable"
        and promotions == beforePlaceDraft,
    "a footprint without an exterior coordinate fails before assignment")
approachReady = true
placed, newMission = expedition.startAtPlace(
    { { id = "delta", actor = reserve } }, place.id, "scout",
    { turnHomeAfterHours = 1 })
check(placed and newMission.scout.destination.x == 80
        and newMission.scout.site.id == place.id
        and newMission.scout.site.knowledge == "map_metadata_unconfirmed",
    "a map exterior direction starts Scout before the destination is loaded")
reserve.x, reserve.y = 78, 20
expedition.pulse()
check(newMission.scout.phase == "outbound"
        and newMission.scout.siteApproachConfirmed ~= true,
    "the team does not claim arrival while the site route is unavailable")
siteArrivalReady = true
scoutClock = scoutClock + 3000
expedition.pulse()
check(newMission.scout.destination.x == 80
        and newMission.scout.destination.y == 19
        and newMission.scout.siteApproachConfirmed == true
        and newMission.scout.phase == "observing",
    "the loaded arrival rechecks access and selects the reachable exterior")
scoutClock = scoutClock + 6000
expedition.pulse()
check(newMission.scout.phase == "observing"
        and newMission.scout.observationReason == "selected_site_not_visible",
    "a selected building remains unconfirmed when only nearby squares are visible")
scoutClock = scoutClock + 30000
expedition.pulse()
check(newMission.scout.phase == "inbound"
        and newMission.scout.observation.status == "unavailable",
    "the sight deadline reports an unconfirmed site before returning")
reserve.x, reserve.y = 23, 20
local placedSave = expedition.export()
check(placedSave.scout.site.street == "Oak St"
        and expedition.prepareReset() and expedition.reset()
        and expedition.restore(placedSave),
    "the selected place description survives a mission restart")
check(expedition.pulse() == true
        and expedition.current().scout.site.id == place.id,
    "the restored leader keeps the selected site identity")
check(expedition.finishAtPlayer(player) == true
        and expedition.lastDebrief().site.id == place.id,
    "the read-only debrief names the same selected site")
do
    local places = SC.ExpeditionPlaces
    local oldPoll, oldReady = places.pollLoadedSiteApproach, siteArrivalReady
    local mode, retained, polls = "pending", nil, 0
    places.pollLoadedSiteApproach = function(siteId, actor, survey)
        polls = polls + 1
        check(siteId == place.id and actor == reserve and type(survey) == "table",
            "the scout polls the selected site's runtime survey")
        if retained then
            check(retained == survey, "a pending survey retains its frontier across pulses")
        end
        if mode == "pending" then
            retained = survey
            survey.fixtureFrontier = true
            return nil, "approach_survey_pending", "pending"
        end
        retained = nil
        return nil, "approach_no_loaded_path", "failed"
    end
    siteArrivalReady = false
    reserve.x, reserve.y = 23, 20
    local started, active = expedition.startAtPlace(
        { { id = "delta", actor = reserve } }, place.id, "scout",
        { turnHomeAfterHours = 1 })
    check(started, "the resumable site approach fixture starts")
    reserve.x, reserve.y = 78, 20
    expedition.pulse()
    check(active.scout.phase == "outbound" and active.scout.siteApproachFailureAt == nil,
        "a pending loaded-site survey does not start the failure timer")
    scoutClock = scoutClock + 31000
    expedition.pulse()
    check(polls == 2 and active.scout.phase == "outbound"
            and active.scout.siteApproachFailureAt == nil
            and expedition.export().scout.siteApproachSurvey == nil,
        "pending work survives the deadline and retains its frontier only in memory")

    mode = "failed"
    scoutClock = scoutClock + 1000
    expedition.pulse()
    check(active.scout.siteApproachFailureAt == scoutClock and active.scout.phase == "outbound",
        "a completed no-path result starts the failure timer")
    mode = "pending"
    scoutClock = scoutClock + 3000
    expedition.pulse()
    scoutClock = scoutClock + 31000
    expedition.pulse()
    check(active.scout.phase == "outbound" and retained ~= nil,
        "a pending retry cannot expire an already started failure timer")
    mode = "failed"
    scoutClock = scoutClock + 1000
    expedition.pulse()
    check(active.scout.phase == "outbound"
            and scoutClock - active.scout.siteApproachFailureAt == 3000,
        "confirmed failure time excludes the pending retry")
    scoutClock = scoutClock + 27000
    expedition.pulse()
    check(active.scout.phase == "inbound" and active.scout.endReason == "site_unreachable",
        "completed failures trigger the existing return after thirty confirmed seconds")
    reserve.x, reserve.y = 23, 20
    check(expedition.finishAtPlayer(player), "the failed site approach can finish at camp")
    places.pollLoadedSiteApproach, siteArrivalReady = oldPoll, oldReady
end
do
    local places = SC.ExpeditionPlaces
    local oldPoll, oldReady = places.pollLoadedSiteApproach, siteArrivalReady
    local mode, polls = "pending", 0
    places.pollLoadedSiteApproach = function()
        polls = polls + 1
        if mode == "pending" then return nil, "approach_search_pending", "pending" end
        return nil, "approach_survey_exhausted", "failed"
    end
    siteArrivalReady = false
    reserve.x, reserve.y = 23, 20
    local started, active = expedition.startAtPlace(
        { { id = "delta", actor = reserve } }, place.id, "scout",
        { turnHomeAfterHours = 1 })
    check(started, "the exhausted site survey fixture starts")
    reserve.x, reserve.y = 78, 20
    expedition.pulse()
    check(polls == 1 and active.scout.siteApproachPendingAt ~= nil
            and active.scout.siteApproachFailureAt == nil,
        "the scout starts a site survey that has not answered yet")
    mode = "exhausted"
    scoutClock = scoutClock + 31000
    expedition.pulse()
    check(polls == 2 and active.scout.phase == "inbound"
            and active.scout.endReason == "site_unreachable",
        "a survey that used its whole slice budget is failure time, so the scout turns home")
    reserve.x, reserve.y = 23, 20
    check(expedition.finishAtPlayer(player), "the exhausted site approach can finish at camp")
    places.pollLoadedSiteApproach, siteArrivalReady = oldPoll, oldReady
end
do
local formerFishing = SC.Fishing
local fishingReady = false
local gearAttempts, gearCancels = 0, 0
local gearAvailable = false
SC.Fishing = {
    bankCandidates = function(actor, radius, limit, offset)
        check(actor == reserve and radius == 1000 and limit == 32
            and offset == 0, "fishing lists banks around the selected leader")
        return { { id = "bank:800:25", anchor = { x = 800, y = 25, z = 0 },
            kind = "fishing_bank", label = "Fishing bank 800, 25" } }, nil, 1
    end,
    bankById = function(actor, id, radius)
        if actor == reserve and id == "bank:800:25" and radius == 1000 then
            return { anchor = { x = 800, y = 25, z = 0 } }
        end
        return nil, "fishing_bank_unavailable"
    end,
    checkGear = function(actor)
        check(actor == reserve, "only the selected leader needs fishing gear")
        return fishingReady, fishingReady and nil or "fishing_rod_missing"
    end,
    prepareGear = function(actor)
        check(actor == reserve, "only the leader physically collects fishing gear")
        gearAttempts = gearAttempts + 1
        return gearAvailable, gearAvailable and "fishing_preparing_rod"
            or "fishing_rod_missing"
    end,
    cancelPreparation = function() gearCancels = gearCancels + 1 end,
    cancel = function() return true end,
}
local fishingChoices = expedition.fishingBankCandidates("delta", 1)
check(#fishingChoices == 1 and fishingChoices[1].kind == "fishing_bank",
    "fishing mission lists shore coordinates instead of building footprints")
local fishingPreview = expedition.previewAtFishingBank(
    { actor = reserve }, fishingChoices[1], "straight")
check(fishingPreview and fishingPreview.mode == "local",
    "a distant listed fishing bank uses the fishing radius during review")
local promotedBeforeFishing = promotions
local departureCount = #departures
local fishStarted, preparedMission = expedition.startAtFishingBank(
    { { id = "delta", actor = reserve, name = "Reserve" } }, "bank:800:25",
    { request = { category = "fish", quantity = 1 }, turnHomeAfterHours = 1 })
check(fishStarted and preparedMission.scout.fishingPreparation
        and promotions == promotedBeforeFishing + 1 and #departures == departureCount,
    "missing gear starts automatic preparation without announcing departure")
expedition.pulse()
check(preparedMission.routeWaypoint == nil and preparedMission.scout.legs == 0
        and preparedMission.scout.search.startedHour == nil,
    "preparation holds walking and the fishing clock before any route leg")
local oldCarPulse, carPulses = SC.ExpeditionCar.pulse, 0
SC.ExpeditionCar.pulse = function() carPulses = carPulses + 1 return true end
preparedMission.scout.vehicle = { state = "walking_to_car" }
expedition.pulse()
check(carPulses == 0, "preparation also holds car boarding and departure")
preparedMission.scout.vehicle = nil
SC.ExpeditionCar.pulse = oldCarPulse
check(expedition.fishingPreparationFor(follower) == nil
        and expedition.updateFishingPreparation(reserve)
        and preparedMission.scout.fishingPreparation.reason == "fishing_rod_missing"
        and gearAttempts == 1,
    "a shortage keeps only the leader waiting for shared storage")
expedition.updateFishingPreparation(reserve)
check(gearAttempts == 1, "a missing supply retries on a bounded cooldown")
local prepSaved = expedition.export()
check(prepSaved.scout.fishingPreparation.retryAt == nil
        and expedition.prepareReset() and expedition.reset(),
    "preparation saves no native references or stale timers")
prepSaved.scout.fishingPreparation.reason = "invented"
check(not expedition.restore(prepSaved), "malformed preparation is rejected")
prepSaved.scout.fishingPreparation.reason = "fishing_rod_missing"
local carPrep = {}
for key, value in pairs(prepSaved) do carPrep[key] = value end
carPrep.schema, carPrep.scout = 6, {}
for key, value in pairs(prepSaved.scout) do carPrep.scout[key] = value end
carPrep.scout.phase, carPrep.scout.travelMode = "walking_to_car", "drive"
carPrep.scout.road = nil
carPrep.scout.vehicle = {
    state = "walking_to_car", leg = "outbound", sqlId = 44,
    script = "Base.CarNormal", seats = { delta = 0 }, parkingZoneId = "zone:42",
    parking = { x1 = 20, y1 = 18, x2 = 27, y2 = 25, z = 0 },
    departure = { x = 23, y = 20, z = 0 }, home = { x = 24, y = 20, z = 0 },
    siteStop = { x = 795, y = 25, z = 0 }, position = { x = 23, y = 20, z = 0 },
    departureFuel = 10, departureHeading = 0,
}
check(expedition.restore(carPrep)
        and expedition.current().scout.vehicle.state == "walking_to_car"
        and expedition.current().scout.fishingPreparation,
    "a saved car preparation resumes without inventing interrupted driving")
expedition.current().suspended = true
check(expedition.reset() and expedition.restore(prepSaved) and expedition.pulse() == true,
    "preparation survives reload without native references or stale timers")
preparedMission = expedition.current()
gearAvailable = true
expedition.updateFishingPreparation(reserve)
check(gearAttempts == 2 and preparedMission.scout.fishingPreparation
        and preparedMission.scout.fishingPreparation.reason == "fishing_preparing_rod",
    "restored preparation automatically resumes physical collection")
fishingReady = true
worldHour = (worldHour or 431.25) + 2
expedition.updateFishingPreparation(reserve)
check(preparedMission.scout.fishingPreparation == nil
        and preparedMission.scout.departureHour == worldHour
        and preparedMission.scout.turnHomeAtHour == worldHour + 1
        and #departures == departureCount + 1 and gearCancels > 0,
    "verified gear starts the trip and its return timer exactly once")
preparedMission.scout.phase = "awaiting_player"
check(expedition.finishAtPlayer(player), "a prepared fishing mission closes normally")
fishingReady = false
local timedPreparation
fishStarted, timedPreparation = expedition.startAtFishingBank(
    { { id = "delta", actor = reserve, name = "Reserve" } }, "bank:800:25",
    { request = { category = "fish", quantity = 1 }, arriveByHour = worldHour + 0.25 })
worldHour = worldHour + 0.5
departureCount, gearAttempts = #departures, 0
check(fishStarted and expedition.updateFishingPreparation(reserve)
        and timedPreparation.scout.phase == "inbound"
        and timedPreparation.scout.fishingPreparation == nil
        and timedPreparation.scout.search.endReason == "arrival_reserve_reached"
        and gearAttempts == 0 and #departures == departureCount,
    "an expired absolute return deadline cancels preparation without departing")
local expiredPreparationSave = expedition.export()
check(expedition.prepareReset() and expedition.reset()
        and expedition.restore(expiredPreparationSave) and expedition.pulse()
        and expedition.finishAtPlayer(player),
    "an expired preparation preserves a valid restorable return clock")
fishingReady = true
check(expedition.fishingGearStatus({
        { id = "delta", actor = reserve, name = "Reserve" },
        { id = "gamma", actor = follower, name = "Follower" },
    }) == true,
    "ungeared escort does not block a geared fishing leader")
local newMission
fishStarted, newMission = expedition.startAtFishingBank(
    { { id = "delta", actor = reserve, name = "Reserve" } }, "bank:800:25",
    { request = { category = "fish", quantity = 1 } })
check(fishStarted and newMission.scout.site == nil
        and newMission.scout.destination.x == 800
        and newMission.scout.destination.y == 25
        and newMission.scout.search.request.category == "fish",
    "fishing launch accepts a distant selected bank without a building")
newMission.scout.phase = "searching"
newMission.scout.search.startedHour, newMission.scout.search.deadlineHour = worldHour, worldHour + 2
newMission.scout.search.fishingBycatch = { pulled = 7, kept = 2, weight = 0.4 }
local fishingSave = expedition.export()
check(fishingSave.scout.search.fishingBycatch ~= newMission.scout.search.fishingBycatch
        and expedition.prepareReset() and expedition.reset()
        and expedition.restore(fishingSave) and expedition.pulse(),
    "an in-progress fishing outing restores its saved bycatch totals")
newMission = expedition.current()
check(newMission and newMission.scout.search.fishingBycatch.pulled == 7
    and newMission.scout.search.fishingBycatch.kept == 2,
    "the pack allowance persists through a cold restore")
newMission.scout.phase = "awaiting_player"
check(expedition.finishAtPlayer(player) == true,
    "the shoreline expedition can close through normal debrief")
local fishingDebrief = expedition.lastDebrief()
check(fishingDebrief.fishingBycatch.pulled == 7
    and fishingDebrief.fishingBycatch.kept == 2
    and #fishingDebrief.acquisitions == 0,
    "the final debrief reports bycatch independently of fish receipts")
SC.Fishing = formerFishing
end
SC.ExpeditionPlaces.siteContainsPoint = function(siteId, x, y, z)
    return siteId == place.id and x >= 70 and x <= 90
        and y >= 10 and y <= 30 and z == 0
end
local siteSearchStarted, siteSearch = expedition.startAtPlace(
    { { id = "delta", actor = reserve } }, place.id, "search",
    { request = { category = "construction", quantity = 1 } })
SC.ExpeditionPlaces._testSquadInside = false
SC.ExpeditionPlaces.actorInsideSite = function()
    return SC.ExpeditionPlaces._testSquadInside
end
SC.ExpeditionPlaces.loadedInteriorCandidates = function()
    return { { x = 80, y = 20, z = 0 } }, nil, SC.ExpeditionPlaces._testEntryPortals or {}
end
SC.ExpeditionPlaces._oldEntryTool = SC.ForceEntry and SC.ForceEntry.tool
if SC.ForceEntry then SC.ForceEntry.tool = function() return nil end end
reserve.x, reserve.y = 78, 20
expedition.pulse()
check(siteSearch.scout.phase == "entering_site"
        and siteSearch.scout.search.startedHour == nil,
    "a Search arrival waits for physical building entry before its loot clock")
follower.x, follower.y = 62, 20
SC.ExpeditionPlaces._oldFollowerSquare = follower.getCurrentSquare
function follower:getCurrentSquare()
    return { getRoom = function() return nil end }
end
siteSearch.roster[#siteSearch.roster + 1] = {
    id = "gamma", actor = follower,
}
SC.ExpeditionPlaces._oldSurvivors = siteSearch.survivors
siteSearch.survivors = siteSearch.survivors or {}
siteSearch.survivors.gamma = true
scoutClock = scoutClock + 2000
expedition.pulse()
do
    local util, places = SC.GameplayUtil, SC.ExpeditionPlaces
    local entryGridSquare, entrySameSquare = util.gridSquare, util.sameSquare
    local entryPortalSquares = places.siteEntryPortalSquares
    util.gridSquare = function(x, y, z) return { x = x, y = y, z = z } end
    util.sameSquare = function(actor, square) return actor.x == square.x and actor.y == square.y end
    places.siteEntryPortalSquares = function(_, portal) return portal.outside, portal.inside end
    local entryTargets = expedition.siteEntryTargetsFor(reserve)
    check(entryTargets == nil and siteSearch.routeWaypoint == nil
            and siteSearch.cohesionHold == nil,
        "floor candidates behind locked doors never start an ordinary interior move")
    local first = { key = "south", signature = "open",
        outside = { x = 79, y = 20, z = 0 }, inside = { x = 80, y = 20, z = 0 } }
    local alternate = { key = "west", signature = "open",
        outside = { x = 80, y = 19, z = 0 }, inside = { x = 80, y = 20, z = 0 } }
    places._testEntryPortals = { first, alternate }
    scoutClock = scoutClock + 3000
    expedition.pulse()
    local targets, verified = expedition.siteEntryTargetsFor(reserve)
    check(verified and targets[1] == first.outside,
        "an unlocked portal rediscovered after the first scan supplies its exterior approach")
    expedition.noteEntryBlocked(reserve, "path_blocked:door_locked", false)
    targets, verified = expedition.siteEntryTargetsFor(reserve)
    check(verified and targets[1] == alternate.outside
            and siteSearch.scout.siteEntryRejected[first.key].retryAt > scoutClock,
        "a failed portal advances to a different threshold for the same room")
    reserve.x, reserve.y = alternate.outside.x, alternate.outside.y
    local outside
    targets, verified, outside = expedition.siteEntryTargetsFor(reserve)
    check(verified and targets[1] == alternate.inside and outside == alternate.outside,
        "the leader crosses only the selected cardinal threshold from its exact exterior tile")
    reserve.x, reserve.y = 78, 20
    places._testEntryPortals, places.siteEntryPortalSquares = nil, entryPortalSquares
    util.gridSquare, util.sameSquare = entryGridSquare, entrySameSquare
end
if SC.ForceEntry then SC.ForceEntry.tool = SC.ExpeditionPlaces._oldEntryTool end
SC.ExpeditionPlaces._oldEntryTool = nil
table.remove(siteSearch.roster)
siteSearch.survivors.gamma = nil
siteSearch.survivors = SC.ExpeditionPlaces._oldSurvivors
SC.ExpeditionPlaces._oldSurvivors = nil
follower.x, follower.y = 100, 100
follower.getCurrentSquare = SC.ExpeditionPlaces._oldFollowerSquare
SC.ExpeditionPlaces._oldFollowerSquare = nil
SC.ExpeditionPlaces._enteringSave = expedition.export()
check(expedition.prepareReset() and expedition.reset()
        and expedition.restore(SC.ExpeditionPlaces._enteringSave)
        and expedition.current().scout.phase == "entering_site",
    "the site-entry phase survives save and load")
siteSearch = expedition.current()
expedition.pulse() -- restore reacquires the promoted leader before movement resumes
SC.ExpeditionPlaces._testSquadInside = true
scoutClock = scoutClock + 1000
expedition.pulse()
check(siteSearch.scout.phase == "searching"
        and siteSearch.scout.search.startedHour ~= nil,
    "loot search begins only after the squad enters the selected building")
siteSearch.scout.phase = "entering_site"
siteSearch.scout.siteEntryStartedAt = scoutClock
siteSearch.scout.search.startedHour = nil
follower.x, follower.y = reserve.x + 2, reserve.y
siteSearch.roster[#siteSearch.roster + 1] = {
    id = "gamma", actor = follower,
}
siteSearch.survivors.gamma = true
SC.ExpeditionPlaces.actorInsideSite = function(_, actor)
    return actor == reserve
end
scoutClock = scoutClock + 1000
expedition.pulse()
check(siteSearch.scout.phase == "searching"
        and siteSearch.scout.search.startedHour ~= nil,
    "an escort beside the door does not keep an entered leader from searching")
table.remove(siteSearch.roster)
siteSearch.survivors.gamma = nil
local scopedSite = expedition.searchSiteFor(reserve)
check(siteSearchStarted and scopedSite.buildingId == place.id,
    "the selected building identity reaches the Search scan")
do
    local target, category, mission, site, radius =
        SC_TEST_CHECK_SEARCH_PROJECTION(reserve, true, "building search before reload")
    check(target == nil and category == "construction" and mission == siteSearch.radioSession
            and site.buildingId == place.id and radius == siteSearch.scout.search.radius,
        "the real search projects its building, live session and exact scan radius")
    local saved = expedition.export()
    check(expedition.prepareReset() and expedition.reset() and expedition.restore(saved)
            and expedition.pulse(),
        "the active building search restores its leader and request")
    siteSearch = expedition.current()
    local _, restoredCategory, restoredMission, restoredSite, restoredRadius =
        SC_TEST_CHECK_SEARCH_PROJECTION(reserve, true, "building search after reload")
    check(restoredCategory == category and restoredMission == mission
            and restoredSite.buildingId == site.buildingId and restoredRadius == radius,
        "reload preserves all persisted search fields through the real projection")
end
;(function()
    local util = SC.GameplayUtil
    local oldCall, oldSquare = util.call, util.squareOf
    util.call = function(value, method, ...)
        if value and type(value[method]) == "function" then return value[method](value, ...), true end
    end
    util.squareOf = function(value) return value end
    SC.ExpeditionNotes = mapNotes
    local shelf, cabinet = actorAt(80, 20), actorAt(81, 20)
    function shelf:getObjectIndex() return 1 end
    function cabinet:getObjectIndex() return 2 end
    local session = siteSearch.radioSession
    check(expedition.noteMapSearchContainer(reserve, session, shelf) == true
        and not expedition.noteMapSearchComplete(reserve, session, place.id),
        "an unfinished native discovery pass leaves a search partial")
    local sources = { [shelf] = true, [cabinet] = true }
    check(not expedition.noteMapSearchComplete(reserve, session, place.id, sources),
        "a scan that knows of an uninspected or reserved source cannot complete")
    check(expedition.noteMapSearchContainer(reserve, session, cabinet) == true
        and not expedition.noteMapSearchContainer(reserve, session, cabinet)
        and expedition.noteMapSearchComplete(reserve, session, place.id, sources),
        "all discovered furniture must have distinct physical-search receipts")
    local mark = mapNotes.pending(siteSearch.scout, "search", place.id)
    check(mark.status == "searched" and mark.facts.containersSearched == 2
        and mark.facts.itemsTaken == 0, "an exhaustive empty search keeps accurate proof")
    SC.ExpeditionNotes = nil
    util.call, util.squareOf = oldCall, oldSquare
end)()
do
    local scout = siteSearch.scout
    local oldPhase, oldFuel = scout.phase, SC.ExpeditionFuel
    scout.phase = "driving_home"
    scout.fuel = {cleaned=true, cleanupRequested=true, stage="returning", endReason="fuel_target_met"}
    scout.vehicle = {state="driving_home", leg="home"}
    SC.ExpeditionFuel = {requestReturn=function() return true end}
    expedition.pulse()
    check(not scout.fuel.cleanupRequested and scout.vehicle.state == "driving_home",
        "cleanup left on an already returning fuel save yields to the home drive")
    scout.phase, scout.fuel, scout.vehicle = oldPhase, nil, nil
    SC.ExpeditionFuel = oldFuel
end
local siteMissionId = siteSearch.radioSession
check(not expedition.noteVerifiedSearchLoot(reserve, {
        verified = true, missionId = siteMissionId,
        requestedCategory = "construction", stableId = "outside-source",
        type = "Base.FiberglassTape", sourceX = 65,
        sourceY = 20, sourceZ = 0,
    }) and #siteSearch.scout.search.acquisitions == 0,
    "verified loot from the next building cannot satisfy this Search")
check(expedition.noteVerifiedSearchLoot(reserve, {
        verified = true, missionId = siteMissionId,
        requestedCategory = "construction", stableId = "inside-source",
        type = "Base.FiberglassTape", sourceX = 80,
        sourceY = 20, sourceZ = 0,
    }) and #siteSearch.scout.search.acquisitions == 1,
    "only a source in the selected building counts toward the request")
;(function()
local formerCanSee = SC.GameplayUtil.canSee
local formerDirectAccess = SC.GameplayUtil.directInteractionAccess
local formerPlayerSquare = player.getCurrentSquare
local formerReserveSquare = reserve.getCurrentSquare
local roomA, roomB = {}, {}
local playerRoom, leaderRoom = roomA, roomB
local sightClear, directlyAccessible = false, false
function player:getCurrentSquare()
    return { x = self.x, y = self.y, z = 0,
        getRoom = function() return playerRoom end }
end
function reserve:getCurrentSquare()
    return { x = self.x, y = self.y, z = 0,
        getRoom = function() return leaderRoom end }
end
local reunionSightChecks = 0
SC.GameplayUtil.canSee = function(viewer)
    if viewer == player then reunionSightChecks = reunionSightChecks + 1 end
    return sightClear
end
SC.GameplayUtil.directInteractionAccess = function()
    return directlyAccessible
end
player.x, player.y = 80, 20
reserve.x, reserve.y = 81, 20
siteSearch.scout.phase = "inbound"
expedition.pulse()
check(expedition.current() == siteSearch,
    "the destination reunion does not release a squad behind a wall")
local sightChecksAfterFirstPulse = reunionSightChecks
expedition.pulse()
check(sightChecksAfterFirstPulse == 1
        and reunionSightChecks == sightChecksAfterFirstPulse,
    "the reunion sight and access test waits its interval instead of running every tick")
scoutClock = scoutClock + 600
sightClear = true
expedition.pulse()
check(expedition.current() == siteSearch,
    "sight through an inaccessible boundary does not release the squad")
scoutClock = scoutClock + 600
directlyAccessible = true
expedition.pulse()
check(expedition.current() == nil,
    "an accessible destination reunion releases the scoped Search")
player.x, player.y = 20, 20
reserve.x, reserve.y = 23, 20
player.getCurrentSquare = formerPlayerSquare
reserve.getCurrentSquare = formerReserveSquare
SC.GameplayUtil.canSee = formerCanSee
SC.GameplayUtil.directInteractionAccess = formerDirectAccess
end)()

local usefulStarted, usefulSearch = expedition.startAtPlace(
    { { id = "delta", actor = reserve } }, place.id, "search",
    { request = { category = "useful", quantity = 1 } })
check(usefulStarted and usefulSearch.scout.search.request.category == "useful",
    "an everything-useful supply request is admitted as a real Search")
usefulSearch.scout.phase = "searching"
usefulSearch.scout.search.startedHour = 431.25
usefulSearch.scout.search.deadlineHour = 432.25
local usefulMissionId = usefulSearch.radioSession
check(not expedition.noteVerifiedSearchLoot(reserve, {
        verified = true, missionId = usefulMissionId,
        requestedCategory = "food", stableId = "useful-wrong-request",
        type = "Base.CannedCorn", sourceX = 80, sourceY = 20,
        sourceZ = 0,
    }) and expedition.noteVerifiedSearchLoot(reserve, {
        verified = true, missionId = usefulMissionId,
        requestedCategory = "useful", stableId = "useful-food",
        type = "Base.CannedCorn", sourceX = 80, sourceY = 20,
        sourceZ = 0,
    }) and #usefulSearch.scout.search.acquisitions == 1,
    "only a verified receipt for the broad request counts toward its quantity")
check(expedition.finishAtPlayer(player) == true,
    "the everything-useful Search releases its leader")

-- Every living member of a Search may use Encounter's own container search.
-- Each exact receipt belongs to the actor carrying it, and the shared target
-- closes the request before a fourth item can be credited.
local scouts = { actorAt(reserve.x + 1, reserve.y),
    actorAt(reserve.x, reserve.y + 1) }
for index, actor in ipairs(scouts) do
    actors["search-mate-" .. index] = actor
    function actor:getCurrentSquare() return { getRoom = function() return {} end } end
end
local formerRand = ZombRand
ZombRand = function() return 0 end
local beforeArrivalSpeech = #departures
local teamStarted, teamSearch = expedition.start({
    { id = "delta", actor = reserve },
    { id = "search-mate-1", actor = scouts[1] },
    { id = "search-mate-2", actor = scouts[2] },
}, {
    kind = "search",
    destination = { x = reserve.x + 12, y = reserve.y, z = 0 },
    request = { category = "useful", quantity = 4 },
})
check(teamStarted == true, "a three-member supply team starts")
local teamArrived = false
for index = 1, 30 do
    scoutClock = scoutClock + 1000
    for _, actor in ipairs(scouts) do
        actor.x, actor.y = reserve.x + 1, reserve.y
    end
    expedition.pulse()
    if teamSearch.scout.phase == "searching" then teamArrived = true break end
    if teamSearch.routeWaypoint then
        reserve.x, reserve.y = teamSearch.routeWaypoint.x, teamSearch.routeWaypoint.y
        expedition.noteRouteWaypointArrived(reserve)
    end
end
check(teamArrived and #departures > beforeArrivalSpeech
        and departures[#departures].topic == "expedition.search_arrival",
    "the arriving squad occasionally calls out before searching")
check(teamArrived and math.abs(teamSearch.scout.search.deadlineHour
        - teamSearch.scout.search.startedHour - 1.25) < 0.0001,
    "a three-carrier request gets enough Search time for separate approaches")
do
    local supportUntil = scoutClock + 3000
    teamSearch.support = { actor = reserve, responders = { ["search-mate-1"] = true },
        untilAt = supportUntil }
    SC_TEST_CHECK_SEARCH_PROJECTION(reserve, false, "active support caller pauses searching")
    SC_TEST_CHECK_SEARCH_PROJECTION(scouts[1], false, "active support responder pauses searching")
    SC_TEST_CHECK_SEARCH_PROJECTION(scouts[2], true, "uninvolved escort keeps searching")
    scoutClock = supportUntil
    SC_TEST_CHECK_SEARCH_PROJECTION(reserve, true, "expired support resumes caller search")
    SC_TEST_CHECK_SEARCH_PROJECTION(scouts[1], true, "expired support resumes responder search")
    teamSearch.support = nil
end
for _, actor in ipairs({ reserve, scouts[1], scouts[2] }) do
    check(expedition.testSearchFor(actor)
            and expedition.testSearchCategoryFor(actor) == "useful"
            and expedition.searchSiteFor(actor) ~= nil,
        "each living member receives the same site-scoped Search")

    local target, category, mission, site, radius =
        SC_TEST_CHECK_SEARCH_PROJECTION(actor, true, "large-request member")
    local scout = teamSearch.scout
    check(target == nil and category == "useful" and mission == teamSearch.radioSession
            and site.x == scout.destination.x and site.y == scout.destination.y
            and site.z == scout.destination.z and radius == scout.search.radius,
        "all large-request members see the same live destination and scan radius")
end
local teamSession = teamSearch.radioSession
for index, actor in ipairs({ reserve, scouts[1], scouts[2] }) do
    check(expedition.noteVerifiedSearchLoot(actor, {
        verified = true, missionId = teamSession,
        requestedCategory = "useful", stableId = "team-loot-" .. index,
        type = "Base.CannedCorn", sourceX = teamSearch.scout.destination.x,
        sourceY = teamSearch.scout.destination.y, sourceZ = 0,
    }) == true, "each member can contribute an exact native loot receipt")
    if index < 3 then
        check(not expedition.testSearchFor(actor)
                and expedition.testSearchFor(scouts[index]),
            "a member who just looted yields the next search turn")
    end
    if index == 1 then
        check(not expedition.testSearchFor(actor) and expedition.noteVerifiedSearchLoot(actor, {
            verified = true, missionId = teamSession, requestedCategory = "useful",
            stableId = "first-carrier-second-item", type = "Base.CannedCorn",
            sourceX = teamSearch.scout.destination.x, sourceY = teamSearch.scout.destination.y, sourceZ = 0,
        }), "a verified second item settles despite the fairness gate for choosing a new search")
        check(not expedition.noteSearchWorkerFailure(scouts[1], "older-trip",
                "nothing_needed")
                and expedition.noteSearchWorkerFailure(scouts[1], teamSession,
                    "nothing_needed")
                and expedition.noteSearchWorkerFailure(scouts[2], teamSession,
                    "approach_timeout")
                and expedition.testSearchFor(reserve)
                and not expedition.testSearchFor(scouts[1])
                and not expedition.testSearchFor(scouts[2]),
            "empty or blocked searchers yield immediately to a productive carrier")
        scoutClock = scoutClock + 30001
        check(expedition.testSearchFor(scouts[1])
                and not expedition.testSearchFor(reserve),
            "empty searchers rejoin fairly after their bounded retry pause")
        local quietAt = teamSearch.scout.search.lastAcquisitionAt
        scoutClock = quietAt + 59999
        SC_TEST_CHECK_SEARCH_PROJECTION(reserve, false, "prior carrier at 59,999 ms")
        SC_TEST_CHECK_SEARCH_PROJECTION(scouts[1], true, "unfilled escort at 59,999 ms")
        scoutClock = quietAt + 60000
        SC_TEST_CHECK_SEARCH_PROJECTION(reserve, true, "prior carrier at 60,000 ms")
        scoutClock = scoutClock + 30002
        check(expedition.testSearchFor(reserve),
            "a quiet search lets a previous carrier resume after sixty seconds")
    end
end
check(#teamSearch.scout.search.acquisitions == 4
        and teamSearch.scout.search.acquisitions[1].memberId == "delta"
        and teamSearch.scout.search.acquisitions[2].memberId == "delta"
        and teamSearch.scout.search.acquisitions[3].memberId == "search-mate-1"
        and teamSearch.scout.search.acquisitions[4].memberId == "search-mate-2"
        and not expedition.testSearchFor(scouts[1]),
    "cargo is attributed to each carrier and the shared quantity closes Search")
local cancelled = {}
SC.Encounter = { cancelScavenge = function(actor)
    cancelled[actor] = true
end }
expedition.pulse()
check(teamSearch.scout.phase == "inbound"
        and cancelled[reserve] and cancelled[scouts[1]]
        and cancelled[scouts[2]],
    "turning home cancels all three container approaches")
SC.Encounter = nil
ZombRand = formerRand
reserve.x, reserve.y = player.x + 1, player.y
for index, actor in ipairs(scouts) do
    actor.x, actor.y = player.x + index + 1, player.y
    actor.testItems = { { stableId = "team-loot-" .. (index + 1) } }
end
reserve.testItems = { { stableId = "team-loot-1" } }
check(expedition.finishAtPlayer(player) == true,
    "the team Search releases its leader after recording all carriers")
check(#expedition.lastDebrief().returnedIds == 3,
    "the debrief finds the three exact requested items on their carriers")
do
local narrowStarted, narrowSearch = expedition.start({
    { id = "delta", actor = reserve },
    { id = "search-mate-1", actor = scouts[1] },
    { id = "search-mate-2", actor = scouts[2] },
}, {
    kind = "search",
    destination = { x = reserve.x + 12, y = reserve.y, z = 0 },
    request = { category = "medicine", quantity = 1 },
})
check(narrowStarted == true, "a one-item supply team starts")
narrowSearch.scout.phase = "searching"
check(expedition.testSearchFor(reserve)
        and not expedition.testSearchFor(scouts[1])
        and not expedition.testSearchFor(scouts[2]),
    "one requested item assigns one searcher instead of crowding the room")
SC_TEST_CHECK_SEARCH_PROJECTION(reserve, true, "one-item request favors leader")
SC_TEST_CHECK_SEARCH_PROJECTION(scouts[1], false, "one-item request withholds first escort")
SC_TEST_CHECK_SEARCH_PROJECTION(scouts[2], false, "one-item request withholds second escort")
check(expedition.noteSearchWorkerFailure(reserve,
        narrowSearch.radioSession, "approach_timeout")
        and not expedition.testSearchFor(reserve)
        and expedition.testSearchFor(scouts[1]),
    "a blocked container approach passes the search turn to an escort")
SC_TEST_CHECK_SEARCH_PROJECTION(reserve, false, "one-item request blocks cooling leader")
SC_TEST_CHECK_SEARCH_PROJECTION(scouts[1], true, "one-item request rotates to first escort")
SC_TEST_CHECK_SEARCH_PROJECTION(scouts[2], false, "one-item request withholds next escort")
scoutClock = scoutClock + 30001
check(expedition.testSearchFor(reserve),
    "a previously blocked searcher becomes eligible after cooldown")
SC_TEST_CHECK_SEARCH_PROJECTION(reserve, true, "one-item request restores leader priority")
SC_TEST_CHECK_SEARCH_PROJECTION(scouts[1], false, "one-item request ends escort turn on cooldown")
check(expedition.prepareReset() and expedition.reset(),
    "the one-item assignment releases cleanly")
end

-- The review names long off-road stretches at either end of a road route.
local realPlan = SC.ExpeditionRoute.plan
SC.ExpeditionRoute.plan = function(actor, goal)
    return { points = { { x = actor.x + 40, y = actor.y, street = "Oak St" },
            { x = goal.x - 60, y = goal.y, street = "Oak St" } },
        index = 1, roadLength = 150, inferredJunctions = 0,
        goal = { x = goal.x, y = goal.y, z = goal.z } }
end
local preview = expedition.previewAtPlace({ actor = reserve }, place, "road")
check(preview ~= nil and preview.mode == "road" and preview.distance == 150
        and preview.offRoadStart == 40 and preview.offRoadEnd == 60,
    "the road preview names the off-road stretches at both ends")
SC.ExpeditionRoute.plan = realPlan

-- The long road itinerary keeps native movement ownership and replans its
-- return from the leader's real position. Save data has no native graph.
local routeCalls = {}
SC.ExpeditionRoute.plan = function(actor, goal, _, avoidance)
    routeCalls[#routeCalls + 1] = { x = actor.x, y = actor.y,
        goalX = goal.x, goalY = goal.y,
        avoidance = avoidance }
    local direction = goal.x >= actor.x and 1 or -1
    return { points = { { x = actor.x + direction * 10, y = actor.y },
            { x = goal.x - direction * 10, y = goal.y } },
        index = 1, fingerprint = "test-roads", goal = {
            x = goal.x, y = goal.y, z = goal.z }, roadLength = 150,
        avoidance = avoidance }
end
SC.ExpeditionRoute.verifyEntry = function() return true end
SC.Config._setForTests("expeditionDestinationRadius", 200)
SC.Config._setForTests("expeditionFishingRadius", 1000)
SC.Config._setForTests("expeditionRoadRoutingEnabled", true)
reserve.x, reserve.y = 23, 20
worldHour = 1100
local roadStarted, roadMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        turnHomeAfterHours = 1, travelMode = "road" })
check(roadStarted == true and roadMission.scout.road ~= nil
        and #routeCalls == 1 and routeCalls[1].x == 23,
    "a 167-tile mission requires a connected road plan")
local outbound = expedition.export()
check(outbound.schema == 5 and outbound.scout.road.phase == "outbound"
        and outbound.scout.road.fingerprint == "test-roads",
    "road save retains a bounded route descriptor")
local ordinaryCached = SC.Senses.cached
SC.Senses.cached = function()
    local threats = {}
    for index = 1, 4 do
        threats[index] = { x = 28, y = 20,
            visible = true, obstructed = false }
    end
    return { valid = true, reflexTime = scoutClock,
        threats = threats }
end
expedition.pulse()
check(#routeCalls == 2 and routeCalls[2].avoidance ~= nil
        and routeCalls[2].avoidance.x == 28
        and roadMission.scout.hordeDetours == 1
        and roadMission.scout.road.avoidance.x == 28,
    "a fresh horde above three times team size cancels the old road intent and replans")
SC.Senses.cached = ordinaryCached
local detourSave = expedition.export()
check(detourSave.scout.road.avoidance.x == 28,
    "the avoided horde area survives a travel checkpoint")
reserve.x = 125
worldHour = 1101.2
scoutClock = scoutClock + 1000
expedition.pulse()
check(roadMission.scout.phase == "inbound"
        and roadMission.scout.road.phase == "inbound"
        and routeCalls[#routeCalls].x == 125
        and routeCalls[#routeCalls].goalX == player.x
        and routeCalls[#routeCalls].avoidance.x == 28,
    "turn-home replans from the actual leader position")
local inbound = expedition.export()
check(inbound.schema == 5 and inbound.scout.road.phase == "inbound"
        and expedition.prepareReset() and expedition.reset()
        and expedition.restore(inbound),
    "an inbound road mission survives a restart")
check(expedition.pulse() == true,
    "the road leader reacquires the second view on restart")
expedition.pulse()
check(routeCalls[#routeCalls].x == 125
        and expedition.current().scout.roadRoute ~= nil,
    "restored road geometry is rebuilt from the current actor")
reserve.x = 23
check(expedition.finishAtPlayer(player) == true,
    "the restored road mission can release its native leader")
local successfulRoadPlan = SC.ExpeditionRoute.plan
SC.ExpeditionRoute.plan = function(actor, goal, continuing, avoidance)
    if avoidance ~= nil and goal.x == 190 then
        return nil, "NO_SAFE_ROAD_DETOUR"
    end
    return successfulRoadPlan(actor, goal, continuing, avoidance)
end
local blockedStarted, blockedMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
check(blockedStarted and blockedMission.scout.phase == "outbound",
    "blocked-road probe starts with a real outbound intent")
SC.Senses.cached = function()
    local threats = {}
    for index = 1, 4 do
        threats[index] = { x = 28, y = 20,
            visible = true, obstructed = false }
    end
    return { valid = true, reflexTime = scoutClock,
        threats = threats }
end
expedition.pulse()
check(blockedMission.scout.phase == "inbound"
        and blockedMission.scout.endReason == "horde_no_safe_detour"
        and blockedMission.scout.road.phase == "inbound"
        and blockedMission.scout.road.avoidance.x == 28
        and blockedMission.technicalIssue == nil,
    "no safe outbound road detour turns the team home around the horde")
SC.Senses.cached = ordinaryCached
SC.ExpeditionRoute.plan = successfulRoadPlan
check(expedition.finishAtPlayer(player) == true,
    "the blocked-road return releases the native leader")
SC.ExpeditionRoute.plan = function(actor, goal, continuing, avoidance)
    if avoidance ~= nil then return nil, "NO_SAFE_ROAD_DETOUR" end
    return successfulRoadPlan(actor, goal, continuing, avoidance)
end
sender.container = {}
reserve.x, reserve.y = 23, 20
local noRadioStarted, noRadioMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
SC.Senses.cached = function()
    local threats = {}
    for index = 1, 4 do
        threats[index] = { x = 28, y = 20,
            visible = true, obstructed = false }
    end
    return { valid = true, reflexTime = scoutClock,
        threats = threats }
end
scoutClock = scoutClock + 1000
expedition.pulse()
check(noRadioStarted and noRadioMission.scout.phase == "inbound"
        and noRadioMission.scout.pause ~= nil
        and noRadioMission.scout.pause.mode == "seeking_shelter"
        and noRadioMission.scout.pause.reported == false,
    "without radio or a safe road home the squad seeks cover")
SC.Senses.cached = ordinaryCached
sender.container = playerInventory
check(expedition.finishAtPlayer(player) == true,
    "the unconnected blocked-road probe releases its native leader")
-- A real player-side receipt exposes three choices. The leader changes course
-- only after its own exact radio acknowledgement, including on the way home.
SCSplitScreenProbe.sendTestRadioWithLeaderText = function(_x, _y, _channel,
        message, guid, codes)
    local device = (string.find(message, "Horde blocks our route", 1, true)
        or string.find(message, "Can't find a way home", 1, true)
        or string.find(message, "Sheltered inside a house", 1, true))
        and sender or receiver
    radioHook(guid, codes, 0, 0, 0, message, device)
end
local function blockingContacts(x)
    SC.Senses.cached = function()
        local threats = {}
        for index = 1, 4 do
            threats[index] = { x = x, y = 20,
                visible = true, obstructed = false }
        end
        return { valid = true, reflexTime = scoutClock,
            threats = threats }
    end
end
SC.ExpeditionRoute.plan = function(actor, goal, continuing, avoidance)
    if avoidance ~= nil then return nil, "NO_SAFE_ROAD_DETOUR" end
    return successfulRoadPlan(actor, goal, continuing, avoidance)
end
for _, answer in ipairs({ "hold_position", "push_on", "return" }) do
    reserve.x, reserve.y = 23, 20
    worldHour = worldHour + 1
    local radioStarted, radioMission = expedition.start(
        { { id = "delta", actor = reserve } },
        { kind = "scout", destination = { x = 190, y = 20, z = 0 },
            travelMode = "road" })
    blockingContacts(28)
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local view = expedition.describeForPlayer(player)
    check(radioStarted and radioMission.scout.phase == "outbound"
            and radioMission.scout.pause ~= nil
            and radioMission.scout.pause.reported == true
            and view.helpRequest ~= nil,
        "blocked outbound road reports the horde to the player radio")
    local ordered, orderReason = expedition.sendRadioOrder(player,
        "expedition_decision", answer)
    check(ordered == true and radioMission.lastRadioOrder.payload == answer
            and (answer == "hold_position"
                and radioMission.scout.pause.mode == "holding"
                or answer == "push_on"
                    and radioMission.scout.pause == nil
                    and radioMission.scout.pushUntilHour > worldHour
                or answer == "return"
                    and radioMission.scout.pause == nil
                    and radioMission.scout.phase == "inbound"),
        "leader acknowledges and applies the selected blocked-road answer: "
            .. answer .. " / " .. tostring(orderReason))
    SC.Senses.cached = ordinaryCached
    check(expedition.finishAtPlayer(player) == true,
        "answered blocked-road mission releases its native leader")
end
reserve.x, reserve.y = 23, 20
worldHour = worldHour + 1
local homeStarted, homeMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        turnHomeAfterHours = 1, travelMode = "road" })
reserve.x = 125
worldHour = worldHour + 1.2
SC.Senses.cached = ordinaryCached
scoutClock = scoutClock + 1000
expedition.pulse()
check(homeStarted and homeMission.scout.phase == "inbound"
        and homeMission.scout.roadRoute ~= nil,
    "the return-road radio probe starts on the home route")
blockingContacts(120)
scoutClock = scoutClock + 1000
expedition.pulse()
check(homeMission.scout.pause ~= nil
        and homeMission.scout.pause.mode == "seeking_shelter"
        and homeMission.scout.pause.reported == true
        and homeMission.scout.trailReturn == true,
    "a blocked return road reports in and diverts toward shelter")
local shelterLookup = SC.ExpeditionPlaces.nearestLoadedShelter
SC.ExpeditionPlaces.nearestLoadedShelter = function()
    return { x = 126, y = 20, z = 0 }
end
local pausedSave
do
    local places, pause = SC.ExpeditionPlaces, homeMission.scout.pause
    local previousPoll, previousPlan = places.pollNearestLoadedShelter, SC.ExpeditionRoute.plan
    local previousPeek = SC.Navigation.peek
    local survey, polls, roadPlans, routeReady = nil, 0, 0, false
    local destination = squareFor(126, 20)
    local route = { reserve:getCurrentSquare(), squareFor(125, 21), squareFor(126, 21), destination }
    local alternate, alternatePolls = false, 0
    places.pollNearestLoadedShelter = function(leader, hazard, excluded, state)
        if alternate then
            alternatePolls = alternatePolls + 1
            check(excluded["verified-house"] and excluded["126:20:0"] and state ~= survey,
                "the stalled proved shelter starts a fresh survey with its building and tile excluded")
            return { x = 127, y = 20, z = 0, buildingId = "alternate-house",
                path = { route[1], destination, squareFor(127, 20) } }, nil, "complete"
        end
        check(leader == reserve and hazard == pause.hazard and type(state) == "table"
                and (survey == nil or state == survey),
            "the walking pause keeps one runtime survey for the current leader and hazard")
        survey, polls = state, polls + 1
        if not routeReady then return nil, "shelter_search_pending", "pending" end
        return { x = 126, y = 20, z = 0, buildingId = "verified-house", path = route }, nil, "complete"
    end
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local attempt = pause.shelterAttempt
    check(polls == 1 and pause.mode == "seeking_shelter" and pause.shelterTarget == nil
            and attempt and attempt.attempts == 0 and attempt.lastProgressAt == nil,
        "a pending shelter survey does not count as an attempt or start the movement watchdog")
    local pendingSave = expedition.export()
    check(pendingSave.scout.pause.shelterSurvey == nil,
        "the transient shelter survey is absent from the saved pause")

    local homeHold = expedition.sendRadioOrder(player, "expedition_decision", "hold_position")
    check(homeHold == true and pause.playerHold == true and pause.mode == "seeking_shelter",
        "a homeward hold order keeps the squad seeking cover and prevents automatic return")
    SC.ExpeditionRoute.plan = function(...)
        roadPlans = roadPlans + 1
        return previousPlan(...)
    end
    scoutClock = scoutClock + 31000
    expedition.pulse()
    check(polls == 2 and pause.mode == "seeking_shelter" and pause.shelterTarget == nil
            and pause.playerHold == true and roadPlans == 0 and attempt.attempts == 0
            and attempt.lastProgressAt == nil,
        "long pending work keeps the operator hold and leaves shelter progress unstarted")

    routeReady = true
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local receipt = expedition.stalledReturnReceiptFor(reserve, destination)
    check(polls == 3 and pause.playerHold == true and attempt.attempts == 1
            and receipt and receipt.lastProgressAt == scoutClock and pause.shelterSurvey == nil,
        "a verified shelter starts the approach watchdog without releasing the operator hold")
    local waypoint = expedition.routeWaypointFor(reserve)
    check(waypoint and waypoint.x == destination.x and waypoint.y == destination.y
            and receipt and receipt.path == route and receipt.source == route[1]
            and receipt.shelterPause == pause and homeMission.scout.legPlan == nil,
        "the ordinary expedition waypoint owns the proved shelter path without planning an intermediate leg")
    check(expedition.stalledReturnReceiptFor(reserve, { x = destination.x, y = destination.y }) == receipt,
        "a reloaded destination square retains the proof to let movement reject changed identity")
    check(expedition.export().scout.stalledReturnReceipt == nil,
        "the loaded-square shelter proof is runtime only")
    local navigation = { path = route, pathIndex = 3 }
    SC.Navigation.peek = function() return navigation end
    receipt.used = true
    reserve.y = route[2].y
    scoutClock = scoutClock + 9000
    expedition.pulse()
    check(expedition.stalledReturnReceiptFor(reserve, destination) == receipt
            and receipt.lastProgressAt == scoutClock and receipt.pathIndex == 3,
        "forward progress on an outward detour survives the generic eight-second waypoint stall")
    local previousRoom = destination.getRoom
    destination.getRoom = function() return destination end
    reserve.x, reserve.y = destination.x, destination.y
    scoutClock = scoutClock + 1000
    expedition.pulse()
    check(pause.mode == "seeking_shelter" and expedition.routeWaypointFor(reserve)
            and expedition.stalledReturnReceiptFor(reserve, destination) == receipt,
        "touching the interior tile waits for acknowledged movement before reporting shelter")
    pausedSave = expedition.export()
    reserve.x, reserve.y, destination.getRoom = route[1].x, route[1].y, previousRoom
    scoutClock = receipt.lastProgressAt + 30001
    expedition.pulse()
    check(pause.mode == "seeking_shelter" and pause.shelterTarget == nil
            and expedition.routeWaypointFor(reserve) == nil and pause.playerHold,
        "a proved route without movement progress expires after thirty seconds and preserves Radio Hold")
    alternate = true
    scoutClock = scoutClock + 2001
    expedition.pulse()
    check(pause.shelterTarget and pause.shelterTarget.x == 127 and attempt.attempts == 2,
        "the next proved shelter is staged after the stalled attempt")

    -- A refused hand-off re-surveys from where the leader stands. Three
    -- refusals per house are retried before one counts against the house.
    local alternateDestination = squareFor(127, 20)
    local function alternateProof()
        return expedition.stalledReturnReceiptFor(reserve, alternateDestination)
    end
    check(alternateProof() and alternateProof().shelterPause == pause,
        "the alternate shelter owns a fresh proof")
    expedition.rejectStalledReturnReceipt(reserve, alternateProof(), "return_entry_proof_lost")
    check(pause.mode == "seeking_shelter" and pause.shelterTarget == nil and attempt.attempts == 1
            and not attempt.excluded["alternate-house"] and pause.shelterRetries == 1
            and expedition.routeWaypointFor(reserve) == nil and alternateProof() == nil,
        "a refused shelter proof is surveyed again instead of excluding the house")
    local surveysBefore = alternatePolls
    scoutClock = scoutClock + 500
    expedition.pulse()
    check(alternatePolls == surveysBefore and pause.shelterTarget == nil,
        "the re-survey waits a moment after a refusal")
    local formerDowntime = SC.Downtime
    SC.Downtime = {
        peek = function() return { active = true } end,
        cancel = function() return false, "fixture_busy" end,
    }
    scoutClock = scoutClock + 600
    expedition.pulse()
    SC.Downtime = formerDowntime
    check(alternatePolls == surveysBefore + 1 and pause.shelterTarget == nil
            and attempt.attempts == 1 and pause.shelterRetries == 2
            and not attempt.excluded["alternate-house"],
        "a refused shelter waypoint is retried after a pause instead of every frame")
    scoutClock = scoutClock + 500
    expedition.pulse()
    check(alternatePolls == surveysBefore + 1 and pause.shelterTarget == nil,
        "a refused waypoint also waits before the next survey")
    scoutClock = scoutClock + 600
    expedition.pulse()
    check(pause.shelterTarget and pause.shelterTarget.x == 127 and attempt.attempts == 2
            and alternateProof(),
        "the re-surveyed house is staged again")
    expedition.rejectStalledReturnReceipt(reserve, alternateProof(), "shelter_route_changed")
    check(pause.shelterRetries == 3 and attempt.attempts == 1 and pause.mode == "seeking_shelter",
        "a third refusal is still retried")
    scoutClock = scoutClock + 1001
    expedition.pulse()
    check(pause.shelterTarget and alternateProof(), "the house is staged for its last retry")
    expedition.rejectStalledReturnReceipt(reserve, alternateProof(), "shelter_route_changed")
    check(pause.mode == "holding" and attempt.excluded["alternate-house"]
            and attempt.excluded["127:20:0"] and pause.shelterRetries == nil
            and expedition.routeWaypointFor(reserve) == nil,
        "after three retries the refusal counts against the house")
    SC.Navigation.peek = previousPeek
    places.pollNearestLoadedShelter, SC.ExpeditionRoute.plan = previousPoll, previousPlan
end
check(pausedSave.scout.pause.shelterTarget.x == 126 and pausedSave.scout.pause.reported == true
        and expedition.prepareReset() and expedition.reset()
        and expedition.restore(pausedSave) and expedition.pulse()
        and expedition.current().scout.pause.shelterTarget.x == 126,
    "the blocked home decision and shelter target survive restart")
local originalReserveSquare = reserve.getCurrentSquare
function reserve:getCurrentSquare()
    local square = originalReserveSquare(self)
    if self.x == 126 then
        square.getRoom = function() return { id = "refuge" } end
    end
    return square
end
reserve.x = 126
scoutClock = scoutClock + 1000
expedition.pulse()
scoutClock = scoutClock + 1000
expedition.pulse()
local shelteredView = expedition.describeForPlayer(player)
check(expedition.current().scout.pause.mode == "sheltered"
        and expedition.current().scout.pause.shelterReported == true
        and shelteredView.helpRequest.shelter == true
        and shelteredView.helpRequest.x == 126,
    "shelter arrival sends a second exact radio report with pickup coordinates")
reserve.getCurrentSquare = originalReserveSquare
SC.ExpeditionPlaces.nearestLoadedShelter = shelterLookup
SC.Senses.cached = ordinaryCached
reserve.x = player.x + 3
check(expedition.finishAtPlayer(player) == true,
    "a sheltered return squad can reunite with the player")
reserve.x, reserve.y = 23, 20
worldHour = worldHour + 1
local trailStarted, trailMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        turnHomeAfterHours = 1, travelMode = "road" })
reserve.x = 125
worldHour = worldHour + 1.2
scoutClock = scoutClock + 1000
expedition.pulse()
trailMission.scout.roadRoute = nil
trailMission.scout.trailReturn = true
trailMission.scout.returnIndex = 1
blockingContacts(120)
scoutClock = scoutClock + 1000
expedition.pulse()
check(trailStarted and trailMission.scout.pause ~= nil
        and trailMission.scout.pause.mode == "seeking_shelter"
        and trailMission.scout.pause.reported == true,
    "a new horde on the reached return trail also requests help")
local unsafeReturn, unsafeReason = expedition.sendRadioOrder(player,
    "expedition_decision", "return")
check(unsafeReturn == false and unsafeReason == "NO_SAFE_ROAD_DETOUR"
        and trailMission.scout.pause ~= nil,
    "an acknowledged return order keeps shelter intent when no safe return exists")
local recoveryProbeSave = (function()
    local scout = trailMission.scout
    local pause = scout.pause
    local saved = expedition.export()
    local plan, snapshot = SC.ExpeditionRoute.plan, SC.Senses.cached
    local observation = SC.ExpeditionRoute.returnObservation
    local supervisor = SC.ActionSupervisor
    local attempts = 0
    SC.ExpeditionRoute.plan = function(...)
        attempts = attempts + 1
        return plan(...)
    end
    pause.recovery = nil
    check(not expedition._pulseBlockedReturn(scout, pause, scoutClock) and attempts == 0,
        "a blocked return waits for its staggered recheck")
    SC.Senses.cached = function() return nil end
    scoutClock = pause.recovery.nextAt
    check(not expedition._pulseBlockedReturn(scout, pause, scoutClock) and attempts == 0,
        "missing sight keeps the hazard without running the road planner")
    SC.ActionSupervisor = { current = function() return { action = "medical" } end }
    scoutClock = pause.recovery.nextAt
    check(not expedition._pulseBlockedReturn(scout, pause, scoutClock) and attempts == 0,
        "an active medical owner blocks route work")
    SC.ActionSupervisor = supervisor
    SC.Senses.cached = function() return { usable = true } end
    SC.ExpeditionRoute.returnObservation = function(_, view) return view and view.usable end
    scoutClock = pause.recovery.nextAt
    check(not expedition._pulseBlockedReturn(scout, pause, scoutClock) and attempts == 1
            and pause.recovery.nextAt - scoutClock >= 4000,
        "a failed retained-hazard route backs off without clearing the pause")
    local lookup = SC.ExpeditionPlaces.nearestLoadedShelter
    local knownShelters = 0
    SC.ExpeditionPlaces.nearestLoadedShelter = function(_, _, excluded)
        knownShelters = knownShelters + 1
        if knownShelters == 1 then return { x = 140, y = 20, z = 0, buildingId = "one" } end
        check(excluded.one and excluded["140:20:0"], "failed shelter is excluded from the second lookup")
        return { x = 145, y = 22, z = 0, buildingId = "two" }
    end
    pause.shelterTarget, pause.shelterAttempt = nil, nil
    check(expedition._seekRecoveryShelter(scout, pause, scoutClock)
            and pause.shelterTarget.x == 140,
        "the first shelter is staged while the road remains blocked")
    scoutClock = scoutClock + 30001
    check(not expedition._seekRecoveryShelter(scout, pause, scoutClock) and pause.shelterTarget == nil,
        "a no-progress shelter attempt is abandoned")
    scoutClock = scoutClock + 2001
    check(expedition._seekRecoveryShelter(scout, pause, scoutClock)
            and pause.shelterTarget.x == 145,
        "a second viable shelter is tried")
    scoutClock = scoutClock + 30001
    check(not expedition._seekRecoveryShelter(scout, pause, scoutClock)
            and pause.mode == "holding" and knownShelters == 2,
        "the squad holds after two stalled shelter attempts")
    -- Outside a walking return there is no house list to exclude from, so a
    -- refusal is surveyed again after a wait, and the fourth one holds.
    local places, formerPoll = SC.ExpeditionPlaces, SC.ExpeditionPlaces.pollNearestLoadedShelter
    local loosePolls = 0
    places.pollNearestLoadedShelter = function()
        loosePolls = loosePolls + 1
        return nil, "shelter_search_pending", "pending"
    end
    local loose = { mode = "seeking_shelter", reason = "fixture_blocked", reported = true,
        hazard = { x = 120, y = 20, radius = 2 }, shelterTarget = { x = 150, y = 20, z = 0 } }
    scout.pause = loose
    check(expedition._retryRecoveryShelter(scout, loose, scoutClock, "fixture_refused")
            and loose.mode == "seeking_shelter" and loose.shelterTarget == nil
            and loose.shelterRetryAt == scoutClock + 1000,
        "a refused shelter outside a walking return is surveyed again")
    expedition.pulse()
    check(loosePolls == 0, "the re-survey waits for its retry time")
    scoutClock = scoutClock + 1001
    expedition.pulse()
    check(loosePolls == 1 and loose.mode == "seeking_shelter",
        "the shelter is surveyed again after the wait")
    expedition._retryRecoveryShelter(scout, loose, scoutClock, "fixture_refused")
    expedition._retryRecoveryShelter(scout, loose, scoutClock, "fixture_refused")
    check(not expedition._retryRecoveryShelter(scout, loose, scoutClock, "fixture_refused")
            and loose.mode == "holding" and loose.shelterRetries == nil,
        "the fourth refusal outside a walking return holds the squad")
    scout.pause = pause
    places.pollNearestLoadedShelter = formerPoll
    local held = expedition.sendRadioOrder(player, "expedition_decision", "hold_position")
    check(held and pause.playerHold and expedition.export().scout.pause.playerHold,
        "only exact radio Hold sets the durable operator hold")
    check(not expedition._pulseBlockedReturn(scout, pause, scoutClock + 30000) and attempts == 1,
        "the operator hold takes priority over automatic recovery")
    SC.ExpeditionPlaces.nearestLoadedShelter = lookup
    SC.Senses.cached, SC.ExpeditionRoute.plan = snapshot, plan
    SC.ExpeditionRoute.returnObservation = observation
    return saved
end)()
local pushed = expedition.sendRadioOrder(player,
    "expedition_decision", "push_on")
check(pushed == true and trailMission.scout.pause == nil
        and trailMission.scout.pushUntilHour > worldHour,
    "an acknowledged push order explicitly releases the blocked trail")
SC.Senses.cached = ordinaryCached
reserve.x = player.x + 3
check(expedition.finishAtPlayer(player) == true,
    "the trail-horde probe releases its native leader")
SC.ExpeditionRoute.plan = successfulRoadPlan
;(function()
    local route = SC.ExpeditionRoute
    local snapshot, observation, verify, entryObserved = SC.Senses.cached,
        route.returnObservation, route.verifyReturnEntry, route.returnEntryObserved
    local navigation, cancel = SC.Navigation.status, SC.Navigation.cancel
    recoveryProbeSave.scout.pause.mode = "holding"
    recoveryProbeSave.scout.pause.playerHold = false
    recoveryProbeSave.scout.pause.reported = false
    reserve.x = 125
    check(expedition.restore(recoveryProbeSave) and expedition.pulse(),
        "a no-receipt saved walking block restores for autonomous rechecks")
    local scout = expedition.current().scout
    local pause = scout.pause
    local cancelled = 0
    SC.Navigation.status = function() return { active = true, action = "ordered_move", target = "131:20:0" } end
    SC.Navigation.cancel = function() cancelled = cancelled + 1 end
    check(expedition.stageRouteWaypoint(reserve, 131, 20, 0), "a prior shelter waypoint is staged")
    SC.Senses.cached = function() return { usable = true } end
    route.returnObservation = function(_, view) return view and view.usable end
    route.returnEntryObserved = function() return true end
    expedition._pulseBlockedReturn(scout, pause, scoutClock)
    do
        -- While the way is looked for in slices, nothing counts as a failure
        -- and the street route is planned once.
        local plans, realPlan, kept = 0, route.plan, nil
        route.plan = function(...) plans = plans + 1 return realPlan(...) end
        route.verifyReturnEntry = function(_, _, search)
            check(search and (kept == nil or kept == search), "one search is kept between pulses")
            kept, search.job = search, {}
            return nil, "return_entry_searching"
        end
        for _ = 1, 3 do
            scoutClock = pause.recovery.nextAt
            check(not expedition._pulseBlockedReturn(scout, pause, scoutClock) and pause.recovery.failures == 0
                    and pause.recovery.nextAt == scoutClock + 25 and scout.pause == pause,
                "an unfinished search is continued, not refused")
        end
        check(plans == 1, "the street route is planned once per search")
        route.plan = realPlan
    end
    route.verifyReturnEntry = function() return { x = 136, y = 20, z = 0 }, nil, {} end
    scoutClock = pause.recovery.nextAt
    check(expedition._pulseBlockedReturn(scout, pause, scoutClock)
            and scout.pause == nil and scout.roadRoute.recoveryEntry.x == 136
            and scout.road.avoidance.x == pause.hazard.x and cancelled == 1,
        "fresh verified detour resumes with the hazard retained and cancels only its owned waypoint")
    local plan, observe, complete = route.plan, route.observeReturnClearance, SC.Senses.isCompleteObservation
    SC.Navigation.status = function() return { active = false } end
    scout.pause, pause.recovery = pause, nil
    route.plan = function(actor, goal, continuing, avoidance)
        if avoidance then return nil, "NO_SAFE_ROAD_DETOUR" end
        return plan(actor, goal, continuing)
    end
    SC.Senses.cached = function() return { origin = { z = 0 }, radius = 24, time = scoutClock } end
    SC.Senses.isCompleteObservation = function() return true end
    route.returnObservation = function(_, view) return view.origin end
    local result, observedAt = "clear", scoutClock
    route.observeReturnClearance = function() return result, nil, observedAt end
    expedition._pulseBlockedReturn(scout, pause, scoutClock)
    scoutClock = pause.recovery.nextAt
    expedition._pulseBlockedReturn(scout, pause, scoutClock)
    scoutClock = pause.recovery.nextAt
    expedition._pulseBlockedReturn(scout, pause, scoutClock)
    scoutClock = scoutClock + 2501
    check(not expedition._pulseBlockedReturn(scout, pause, scoutClock) and scout.pause == pause,
        "a single repeated observation cannot retire the saved hazard")
    result, observedAt = "unobserved", scoutClock
    scoutClock = pause.recovery.nextAt
    check(not expedition._pulseBlockedReturn(scout, pause, scoutClock) and pause.recovery.clearSince == nil,
        "an observation gap starts the clearance window over")
    result = "clear"
    scoutClock = pause.recovery.nextAt
    expedition._pulseBlockedReturn(scout, pause, scoutClock)
    scoutClock = pause.recovery.nextAt
    observedAt = scoutClock
    expedition._pulseBlockedReturn(scout, pause, scoutClock)
    scoutClock = scoutClock + 2501
    observedAt = scoutClock
    do
        -- The last check before walking on is sliced like the others.
        local verify, kept, before = route.verifyReturnEntry, nil, pause.recovery.failures
        route.verifyReturnEntry = function(_, _, search, known)
            check(known == pause.recovery.clearPath, "the last check starts from the way just seen clear")
            check(search and (kept == nil or kept == search), "the last check keeps one search")
            kept = search
            return nil, "return_entry_searching"
        end
        for _ = 1, 2 do
            check(not expedition._pulseBlockedReturn(scout, pause, scoutClock) and scout.pause == pause
                    and pause.recovery.clearRoute and pause.recovery.failures == before,
                "an unfinished last check is continued, not refused")
            scoutClock = pause.recovery.nextAt
            observedAt = scoutClock
        end
        route.verifyReturnEntry = verify
    end
    check(expedition._pulseBlockedReturn(scout, pause, scoutClock)
            and scout.pause == nil and scout.road.avoidance == nil,
        "only sustained distinct clear evidence admits the freshly verified unavoided leg")
    route.plan, route.observeReturnClearance, SC.Senses.isCompleteObservation = plan, observe, complete
    SC.Senses.cached, route.returnObservation = snapshot, observation
    route.verifyReturnEntry, route.returnEntryObserved = verify, entryObserved
    SC.Navigation.status, SC.Navigation.cancel = navigation, cancel
    reserve.x = player.x + 3
    check(expedition.finishAtPlayer(player), "the recovered walking squad can hand back control")
end)()
;(function()
    local route, nav, util = SC.ExpeditionRoute, SC.Navigation, SC.GameplayUtil
    local cached, observe, verify, entryObserved = SC.Senses.cached,
        route.returnObservation, route.verifyReturnEntry, route.returnEntryObserved
    local plan, status, peek, cancel, gridSquare, isMoving =
        route.plan, nav.status, nav.peek, nav.cancel, util.gridSquare, reserve.isMoving
    local originalCombat, originalDecision, originalNative = SC.Combat, SC.Decision, SC.NativeActions
    reserve.x, reserve.y = 125, 21
    check(expedition.restore(recoveryProbeSave) and expedition.pulse(),
        "the horde-hold fixture restores the leader with no radio receipt")
    local scout = expedition.current().scout
    local pause = scout.pause
    pause.hazard = { x = 90, y = 20, radius = 4 }
    pause.recovery = { nextAt = scoutClock, failures = 0 }
    local path = {}
    for x = 125, 136 do path[#path + 1] = squareFor(x, 21) end
    local idleRoute = { pathSearch = {} }
    local active, moving, nativePhase, ready, known = true, false, "none", true, true
    local calls, cancelled, safe = 0, 0, false
    SC.Decision = { peek = function() return { current = "combat", lastHandledAt = scoutClock } end }
    SC.Combat = { peek = function() return { active = active } end }
    SC.NativeActions = {
        activityStatus = function() return nativePhase end,
        combatReadiness = function() return ready end,
    }
    reserve.isMoving = function() return moving end
    util.gridSquare = function(x, y, z) return z == 0 and squareFor(x, y) or nil end
    nav.peek = function() return idleRoute end
    nav.status = function()
        return { active = idleRoute ~= nil, phase = "planning", action = "combat_retreat" }
    end
    nav.cancel = function(actor, reason)
        assert(actor == reserve and reason == "expedition_idle_retreat_replaced")
        idleRoute, cancelled = nil, cancelled + 1
        return true
    end
    SC.Senses.cached = function() return known and { time = scoutClock } or nil end
    route.returnObservation = function(_, view) return view end
    route.plan = function(actor, goal, continuing, hazard)
        calls = calls + 1
        return plan(actor, goal, continuing, hazard)
    end
    route.verifyReturnEntry = function() return { x = 136, y = 21, z = 0 }, nil, path end
    route.returnEntryObserved = function(_, proof)
        return safe and proof == path, "return_entry_horde"
    end
    local function retry()
        scoutClock = pause.recovery.nextAt
        return expedition._pulseBlockedReturn(scout, pause, scoutClock)
    end
    for _ = 1, 4 do retry() end
    check(calls == 0 and cancelled == 0, "active combat keeps its own retreat")
    active, moving = false, true
    for _ = 1, 4 do retry() end
    check(calls == 0 and cancelled == 0, "a moving leader retains the retreat")
    moving, nativePhase = false, "result_pending"
    for _ = 1, 4 do retry() end
    check(calls == 0 and cancelled == 0, "a pending native result retains ownership")
    nativePhase, ready = "none", false
    retry()
    check(calls == 0 and cancelled == 0, "a native swing or recovery blocks a stationary handoff")
    ready, known = true, false
    retry()
    check(calls == 0 and cancelled == 0 and scout.pause == pause,
        "a stalled retreat still needs a fresh observation")
    known = true
    retry()
    check(cancelled == 0 and scout.pause == pause, "an unsafe alternate preserves the old retreat and hazard")
    safe = true
    check(retry() and calls == 2 and cancelled == 1 and scout.pause == nil
            and scout.road.avoidance.x == pause.hazard.x,
        "idle combat planning yields to an observed safe route while retaining the hazard")
    local receipt = expedition.stalledReturnReceiptFor(reserve, path[#path])
    check(receipt and receipt.path == path and not receipt.used,
        "the recovery hands Navigation the exact observed path")
    expedition.rejectStalledReturnReceipt(reserve, receipt, "return_entry_proof_lost")
    check(scout.pause == pause and scout.roadAvoidance.x == pause.hazard.x
            and scout.pause.recovery.nextAt > scoutClock,
        "a lost recovery proof restores the same horde hold and hazard")
    route.plan, route.returnObservation = plan, observe
    route.verifyReturnEntry, route.returnEntryObserved = verify, entryObserved
    SC.Senses.cached = cached
    nav.status, nav.peek, nav.cancel, util.gridSquare = status, peek, cancel, gridSquare
    reserve.isMoving = isMoving
    SC.Combat, SC.Decision, SC.NativeActions = originalCombat, originalDecision, originalNative
    reserve.x, reserve.y = player.x + 3, 20
    check(expedition.finishAtPlayer(player), "the reproduced horde hold can be released normally")
end)()
;(function()
    -- A site-entry timeout can put an unstarted Search on a road return
    -- before a horde forces that return to hold and the player saves.
    local saved = recoveryProbeSave
    local scout = saved.scout
    scout.kind = "search"
    scout.search = { request = { category = "useful", quantity = 8 },
        acquisitions = {}, radius = 5, endReason = "site_entry_blocked" }
    scout.site = nil
    check(not expedition.restore(saved), "a site-entry timeout requires a site")
    scout.site = { id = "unresolved", label = "Gas station",
        knowledge = "map_metadata_unconfirmed", street = "KY-60" }
    check(not expedition.restore(saved), "a site-entry timeout cannot restore a malformed site")
    scout.site.id = "8040:11137:8052:11164"
    scout.search.acquisitions[1] = { id = "acquired", itemType = "Base.Hammer", memberId = "delta" }
    check(not expedition.restore(saved), "an unstarted site Search cannot have loot")
    scout.search.acquisitions[1] = nil
    check(expedition.restore(saved), "a valid unstarted site Search can restore its blocked return")
    local restored = expedition.export().scout
    check(restored.phase == "inbound" and restored.search.startedHour == nil
            and restored.search.endReason == "site_entry_blocked"
            and restored.pause.reason == "return_horde_blocked"
            and restored.pause.hazard.x == scout.pause.hazard.x
            and restored.pause.playerHold == false,
        "the restored site Search retains the original hold and hazard")
    check(expedition.prepareReset() and expedition.reset(), "the site return fixture can be reset")
end)()
;(function()
    local send, fishing = SCSplitScreenProbe.sendTestRadioWithLeaderText, SC.Fishing
    local transmissions, contacts, acknowledged = 0, false, false
    SC.Fishing = { checkGear = function() return true end, cancel = function() return true end }
    SC.Senses.cached = function()
        local snapshot = { valid = true, threatCount = contacts and 1 or 0 }
        -- A complete scan can take the place of an immediate refresh. Use
        -- both timestamp forms across the same work pause.
        if acknowledged then snapshot.reflexTime = scoutClock
        else snapshot.time = scoutClock end
        return snapshot
    end
    SCSplitScreenProbe.sendTestRadioWithLeaderText = function(_, _, _, message, guid, codes)
        check(codes:find("^WORK%-HOLD%-") and message:find("Holding work", 1, true),
            "a sustained job pause uses the native trip notice")
        transmissions = transmissions + 1
        radioHook(guid, codes, 0, 0, 0, message, acknowledged and sender or receiver)
    end
    reserve.x, reserve.y = 23, 20
    worldHour = worldHour + 1
    local started, trip = expedition.start({ { id = "delta", actor = reserve } }, {
        kind = "search", destination = { x = 80, y = 20, z = 0 },
        request = { category = "fish", quantity = 1 }, turnHomeAfterHours = 6 })
    check(started, "the fishing work-hold probe launches through the normal trip controller")
    reserve.x = 80
    expedition.pulse()
    check(trip.scout.phase == "searching", "physical bank arrival starts the fishing timer")
    local deadline = trip.scout.search.deadlineHour
    contacts = true
    local function advance(seconds)
        for _ = 1, seconds do
            scoutClock = scoutClock + 1000
            worldHour = worldHour + 0.015
            expedition.pulse()
        end
    end
    advance(120)
    check(transmissions == 0 and trip.scout.workSafetyHold and trip.scout.workSafetyHold.blocked,
        "only a sustained safety pause is reported")
    advance(1)
    check(transmissions == 1 and not trip.scout.workSafetyHold.reported,
        "a receipt from the wrong receiver does not mark the radio report delivered")
    acknowledged = true
    advance(29)
    check(transmissions == 1, "an undelivered work notice retries on the radio cooldown")
    advance(1)
    check(transmissions == 2 and trip.scout.workSafetyHold.reported
        and trip.scout.phase == "searching" and worldHour > deadline
        and trip.scout.search.deadlineHour > worldHour,
        "the exact player radio gets the report and the hold preserves remaining fishing time")
    advance(38)
    check(transmissions == 2, "an acknowledged work pause is not broadcast repeatedly")
    contacts = false
    advance(6)
    check(not trip.scout.workSafetyHold and trip.scout.phase == "searching"
        and expedition.fishingRequestFor(reserve), "a cleared shore resumes the original fishing job")
    contacts = true
    worldHour = trip.scout.turnHomeAtHour
    advance(1)
    check(trip.scout.phase == "inbound" and trip.scout.search.endReason == "return_time_reached",
        "a requested turn-home deadline still applies during a fresh safety hold")
    SC.Senses.cached, SC.Fishing = ordinaryCached, fishing
    SCSplitScreenProbe.sendTestRadioWithLeaderText = send
    reserve.x = player.x + 3
    check(expedition.finishAtPlayer(player), "the safety-hold probe releases its crew at camp")
end)()
;(function()
    local returnPlans = 0
    SC.ExpeditionRoute.plan = function(actor, goal, continuing, avoidance)
        if continuing and goal.x == player.x then
            returnPlans = returnPlans + 1
            return nil, "NO_RETURN_ROAD"
        end
        return successfulRoadPlan(actor, goal, continuing, avoidance)
    end
    reserve.x, reserve.y = 23, 20
    worldHour = 1200
    local started, active = expedition.start(
        { { id = "delta", actor = reserve } },
        { kind = "scout", destination = { x = 190, y = 20, z = 0 },
            turnHomeAfterHours = 1, travelMode = "road" })
    active.scout.trail = {
        { x = 23, y = 20, z = 0 },
        { x = 60, y = 20, z = 0 },
        { x = 100, y = 20, z = 0 },
    }
    reserve.x = 100
    worldHour = 1201.2
    scoutClock = scoutClock + 1000
    expedition.pulse()
    local saved = expedition.export()
    check(started and active.scout.phase == "inbound"
            and active.scout.trailReturn == true
            and active.scout.returnIndex == 2
            and active.technicalIssue == nil and returnPlans == 1
            and saved.scout.trailReturn == true,
        "failed inbound road planning falls back to reached trail instead of pausing")
    check(expedition.roadCombatFor(reserve)
            and expedition.roadCombatFor(reserve).radius == 2.5,
        "road return keeps its short combat leash on reached trail legs")
    check(expedition.prepareReset() and expedition.reset()
            and expedition.restore(saved) and expedition.pulse(),
        "trail return survives reload with its native leader")
    scoutClock = scoutClock + 2000
    expedition.pulse()
    check(expedition.current().scout.trailReturn == true
            and expedition.current().technicalIssue == nil
            and returnPlans == 1,
        "restored trail return does not retry the failed road graph every pulse")
    saved.scout.trailReturn = nil
    check(expedition.prepareReset() and expedition.reset()
            and expedition.restore(saved) and expedition.pulse(),
        "an older inbound road save can restore its native leader")
    scoutClock = scoutClock + 2000
    expedition.pulse()
    check(expedition.current().scout.trailReturn == true
            and expedition.current().technicalIssue == nil
            and returnPlans == 2,
        "an older inbound road save can recover when its new route fails")
    reserve.x = player.x + 3
    check(expedition.finishAtPlayer(player) == true,
        "trail return can still release the native view at the player")
    SC.ExpeditionRoute.plan = successfulRoadPlan
end)()
local savedMedical = SC.Medical
local escort = actorAt(24, 20)
actors.escort = escort
SC.Medical = { assessCached = function(actor)
    return { health = actor == reserve and 40 or 100,
        bleedingCount = actor == reserve and 1 or 0 }
end }
local woundedStarted, woundedMission = expedition.start(
    { { id = "delta", actor = reserve }, { id = "escort", actor = escort } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
local beforeWithdrawalPlans = #routeCalls
check(woundedStarted and expedition.roadCombatFor(escort)
        and expedition.roadCombatFor(escort).radius == 2.5,
    "a road follower shares the leader's short combat pursuit leash")
scoutClock = scoutClock + 1000
SC.Senses.cached = function()
    local threats = {}
    for index = 1, 3 do
        threats[index] = { x = 28, y = 20,
            visible = true, obstructed = false }
    end
    return { valid = true, reflexTime = scoutClock, threats = threats }
end
expedition.pulse()
check(woundedStarted and woundedMission.scout.phase == "inbound"
        and woundedMission.scout.endReason == "squad_wounded"
        and #routeCalls == beforeWithdrawalPlans + 1
        and routeCalls[#routeCalls].goalX == player.x
        and routeCalls[#routeCalls].avoidance ~= nil,
    "a bleeding low-health member turns the whole road squad home around a smaller group")
SC.Senses.cached = ordinaryCached
check(expedition.finishAtPlayer(player) == true,
    "the wounded squad can release its leader after turning home")
escort.x = reserve.x + 1
worldHour = 1300
local woundedSearchStarted, woundedSearch = expedition.start(
    { { id = "delta", actor = reserve }, { id = "escort", actor = escort } },
    { kind = "search", destination = { x = 190, y = 20, z = 0 },
        request = { category = "construction", quantity = 1 },
        travelMode = "straight" })
woundedSearch.scout.phase = "searching"
woundedSearch.scout.search.startedHour = worldHour
woundedSearch.scout.search.deadlineHour = worldHour + 1
escort.x = reserve.x + 50
scoutClock = scoutClock + 1000
expedition.pulse()
check(woundedSearchStarted and woundedSearch.scout.phase == "inbound"
        and woundedSearch.scout.search.endReason == "squad_wounded",
    "a wounded Search squad returns even while one follower is separated")
escort.x = reserve.x + 1
check(expedition.finishAtPlayer(player) == true,
    "the wounded Search can release its leader")
SC.Medical = { assessCached = function()
    return { health = 100, bleedingCount = 0 }
end }
escort.x = reserve.x + 1
local deadlineStarted, deadlineSearch = expedition.start(
    { { id = "delta", actor = reserve }, { id = "escort", actor = escort } },
    { kind = "search", destination = { x = 190, y = 20, z = 0 },
        request = { category = "construction", quantity = 1 },
        travelMode = "straight" })
deadlineSearch.scout.phase = "searching"
deadlineSearch.scout.search.startedHour = worldHour - 1
deadlineSearch.scout.search.deadlineHour = worldHour
escort.x = reserve.x + 50
scoutClock = scoutClock + 1000
expedition.pulse()
check(deadlineStarted and deadlineSearch.scout.phase == "inbound"
        and deadlineSearch.scout.search.endReason == "search_deadline",
    "a Search deadline takes effect before waiting for a distant follower")
escort.x = reserve.x + 1
check(expedition.finishAtPlayer(player) == true,
    "the deadline Search can release its leader")
SC.Medical = savedMedical
escort.x = reserve.x + 1
local sharedSightStarted, sharedSight = expedition.start(
    { { id = "delta", actor = reserve }, { id = "escort", actor = escort } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
local memberContacts = { [reserve] = {}, [escort] = {} }
for _, member in ipairs({ reserve, escort }) do
    for index = 1, 4 do
        memberContacts[member][index] = { actor = {},
            x = reserve.x + 5, y = reserve.y,
            visible = true, obstructed = false }
    end
end
SC.Senses.cached = function(actor)
    return { valid = true, reflexTime = scoutClock,
        threats = memberContacts[actor] }
end
local beforeSharedSightPlans = #routeCalls
scoutClock = scoutClock + 1000
expedition.pulse()
check(sharedSightStarted and sharedSight.scout.hordeDetours == 1
        and #routeCalls == beforeSharedSightPlans + 1
        and routeCalls[#routeCalls].avoidance ~= nil
        and routeCalls[#routeCalls].avoidance.seen == 8,
    "contacts seen across the squad trigger a detour above the team threshold")
SC.Senses.cached = ordinaryCached
check(expedition.finishAtPlayer(player) == true,
    "the shared-sight squad releases its leader")
actors.escort = nil
local stalledStarted, stalledMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
stalledMission.scout.phase = "inbound"
stalledMission.scout.returnIndex = 0
stalledMission.scout.replans = 5
stalledMission.scout.bestDistanceToWaypoint = 10
stalledMission.scout.lastProgressAt = scoutClock - 31000
stalledMission.scout.waypointStagedAt = scoutClock - 31000
stalledMission.scout.nextHordeCheckAt = scoutClock + 10000
stalledMission.routeWaypoint = { x = reserve.x + 10, y = reserve.y, z = 0 }
SC.Senses.cached = function()
    return { valid = true, reflexTime = scoutClock,
        threats = { { x = reserve.x + 5, y = reserve.y,
            visible = true, obstructed = false } } }
end
local beforeStallPlans = #routeCalls
scoutClock = scoutClock + 1000
expedition.pulse()
check(stalledStarted and stalledMission.technicalIssue == nil
        and stalledMission.scout.hordeDetours == 1
        and stalledMission.scout.replans == 0
        and #routeCalls == beforeStallPlans + 1
        and routeCalls[#routeCalls].avoidance ~= nil,
    "a single roadside contact that stalls inbound combat gets one alternate-road plan")
SC.Senses.cached = ordinaryCached
check(expedition.finishAtPlayer(player) == true,
    "the combat-stall detour can release the native leader")
local savedRoadPlan = SC.ExpeditionRoute.plan
local failedDetourStarted, failedDetour = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
failedDetour.scout.phase = "inbound"
failedDetour.scout.replans = 5
failedDetour.scout.bestDistanceToWaypoint = 10
failedDetour.scout.lastProgressAt = scoutClock - 31000
failedDetour.scout.waypointStagedAt = scoutClock - 31000
failedDetour.scout.nextHordeCheckAt = scoutClock + 10000
failedDetour.routeWaypoint = { x = reserve.x + 10, y = reserve.y, z = 0 }
SC.ExpeditionRoute.plan = function(actor, goal, continuing, avoidance)
    if avoidance then return nil, "NO_SAFE_ROAD" end
    return savedRoadPlan(actor, goal, continuing, avoidance)
end
SC.Senses.cached = function()
    return { valid = true, reflexTime = scoutClock,
        threats = { { x = reserve.x + 5, y = reserve.y,
            visible = true, obstructed = false } } }
end
scoutClock = scoutClock + 1000
expedition.pulse()
check(failedDetourStarted and failedDetour.technicalIssue == nil
        and failedDetour.scout.trailReturn == true
        and failedDetour.scout.road.avoidance ~= nil
        and failedDetour.scout.road.avoidance.seen == nil
        and expedition.roadCombatFor(reserve).radius == 2.5,
    "failed combat detour keeps the observed hazard and combat leash on trail return")
SC.ExpeditionRoute.plan = savedRoadPlan
SC.Senses.cached = ordinaryCached
check(expedition.finishAtPlayer(player) == true,
    "the protected trail return can release the native leader")
local meetingStarted, meetingMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 80, y = 20, z = 0 },
        travelMode = "straight" })
check(meetingStarted == true, "return rendezvous probe starts")
check(expedition.roadCombatFor(reserve) == nil,
    "straight expedition travel has no road combat leash")
meetingMission.scout.phase = "inbound"
meetingMission.scout.returnIndex = 0
reserve.x = player.x + 9
scoutClock = scoutClock + 2000
expedition.pulse()
check(meetingMission.scout.phase == "inbound"
        and meetingMission.routeWaypoint ~= nil,
    "leader continues toward the player at nine tiles instead of waiting too far away")
reserve.x = player.x + 3
check(expedition.finishAtPlayer(player) == true,
    "return rendezvous probe releases the native view")
reserve.x = player.x + 3
local originalFindPath = SC.Navigation.findPath
SC.Navigation.findPath = function() return nil end
local straightStarted, straightMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "straight" })
check(straightStarted == true and straightMission.scout.road == nil
        and expedition.export().schema == 5,
    "straight travel can target 200 tiles without inventing a road")
expedition.pulse()
scoutClock = scoutClock + 31000
for _ = 1, 500 do
    expedition.pulse()
    if straightMission.scout.phase == "inbound" then break end
    scoutClock = scoutClock + 250
end
check(straightMission.scout.phase == "inbound"
        and straightMission.scout.endReason == "straight_path_unreachable"
        and straightMission.technicalIssue == nil,
    "a blocked straight outbound path turns the team home: "
        .. tostring(straightMission.scout.phase) .. "/"
        .. tostring(straightMission.scout.endReason) .. "/"
        .. tostring(straightMission.scout.lastPlanFailure) .. "/"
        .. tostring(straightMission.scout.legPlan
            and straightMission.scout.legPlan.index) .. "/"
        .. tostring(straightMission.scout.firstPlanFailureAt))
SC.Navigation.findPath = originalFindPath
check(expedition.finishAtPlayer(player) == true,
    "the straight-path fallback releases the leader after return")

-- A Search can turn home before it ever started looking in containers.
reserve.x, reserve.y = 23, 20
local earlyStarted, earlySearch = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "search", destination = { x = 80, y = 20, z = 0 },
        request = { category = "construction", quantity = 2 },
        travelMode = "straight" })
check(earlyStarted == true, "the pre-search recall probe starts")
earlySearch.scout.trail = {
    { x = 23, y = 20, z = 0 }, { x = 40, y = 20, z = 0 },
    { x = 50, y = 20, z = 0 },
}
reserve.x = 55
earlySearch.scout.replans = 5
earlySearch.scout.firstPlanFailureAt = scoutClock - 31000
earlySearch.scout.lastPlanFailure = "old_outbound_goal"
earlySearch.scout.lastStalledTarget = { x = 60, y = 20, z = 0 }
earlySearch.scout.lastPlanAt = scoutClock
local recalled, recallReason = expedition.sendRadioOrder(player,
    "return_now", "now")
check(recalled == true and recallReason == "returning"
        and earlySearch.scout.phase == "inbound"
        and earlySearch.scout.returnIndex == 3
        and earlySearch.scout.replans == 0
        and earlySearch.scout.firstPlanFailureAt == nil
        and earlySearch.scout.lastPlanFailure == nil
        and earlySearch.scout.lastStalledTarget == nil
        and earlySearch.scout.lastPlanAt == nil,
    "mid-leg recall retraces the reached corner with clean inbound planning")
local earlySaved = expedition.export()
local invalidEarly = expedition.export()
invalidEarly.scout.search.endReason = "quantity_met"
check(earlySaved.scout.search.startedHour == nil
        and earlySaved.scout.search.endReason == "radio_return"
        and expedition.prepareReset() and expedition.reset()
        and not expedition.restore(invalidEarly)
        and expedition.restore(earlySaved),
    "a pre-search recall restores while an invented completed Search does not")
reserve.x = player.x + 3
check(expedition.pulse() and expedition.finishAtPlayer(player),
    "the restored pre-search return can rejoin the player")

reserve.x, reserve.y = 23, 20
local heldStarted, heldRoad = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
check(heldStarted == true, "the held-road recall probe starts")
local heldHazard = { x = 80, y = 20, radius = 10 }
heldRoad.scout.pause = { mode = "holding",
    reason = "horde_no_safe_detour", hazard = heldHazard,
    reported = true }
local heldReturn = expedition.sendRadioOrder(player, "return_now", "now")
check(heldReturn == true and heldRoad.scout.phase == "inbound"
        and heldRoad.scout.pause == nil
        and heldRoad.scout.road.avoidance ~= nil
        and heldRoad.scout.road.avoidance.x == heldHazard.x,
    "general radio recall releases a hold and retains its known hazard")
reserve.x = player.x + 3
check(expedition.finishAtPlayer(player),
    "the recalled held-road squad can rejoin the player")

reserve.x, reserve.y = 23, 20
local trailSavedStarted, arrivedTrail = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
check(trailSavedStarted == true, "the reached-trail restore probe starts")
arrivedTrail.scout.phase = "awaiting_player"
arrivedTrail.scout.travelBudget = nil -- fixture changes direction without a return command
arrivedTrail.scout.trailReturn = true
arrivedTrail.scout.returnIndex = 0
arrivedTrail.scout.road.phase = "inbound"
arrivedTrail.scout.road.goal = { x = player.x, y = player.y, z = 0 }
local awaitingTrail = expedition.export()
check(expedition.prepareReset() and expedition.reset()
        and expedition.restore(awaitingTrail)
        and expedition.current().scout.phase == "awaiting_player"
        and expedition.current().scout.trailReturn == true,
    "an arrived trail-return itinerary remains restorable while awaiting the player")
reserve.x = player.x + 3
check(expedition.pulse() and expedition.finishAtPlayer(player),
    "the restored trail return can finish")

do
    local carSave = {}
    for key, value in pairs(awaitingTrail) do carSave[key] = value end
    carSave.schema = 6
    carSave.scout = {}
    for key, value in pairs(awaitingTrail.scout) do carSave.scout[key] = value end
    carSave.scout.phase, carSave.scout.travelMode = "driving_out", "drive"
    carSave.scout.road, carSave.scout.trailReturn = nil, nil
    carSave.scout.vehicle = {
        state = "driving_out", leg = "outbound", sqlId = 44,
        script = "Base.CarNormal", seats = { delta = 0 },
        parkingZoneId = "zone:42",
        parking = { x1 = 20, y1 = 18, x2 = 27, y2 = 25, z = 0 },
        departure = { x = 23, y = 20, z = 0 },
        home = { x = 24, y = 20, z = 0 },
        siteStop = { x = 185, y = 20, z = 0 },
        position = { x = 80, y = 20, z = 0 },
        departureFuel = 10,
        departureHeading = 0,
    }
    check(expedition.restore(carSave)
            and expedition.current().scout.vehicle.state == "interrupted_by_load"
            and expedition.current().scout.travelMode == "drive",
        "schema six preserves the car and converts a moving save to checked restart")
    local recalledCar = expedition.current()
    recalledCar.scout.phase = "boarding_home"
    recalledCar.scout.vehicle.leg = "home"
    recalledCar.scout.vehicle.state = "boarding_home"
    recalledCar.scout.endReason = "radio_return"
    recalledCar.scout.travelBudget = { version = 1,
        phase = "outbound", limit = 256 }
    recalledCar.scout.legs = 180
    local recalledCarSave = expedition.export()
    check(recalledCarSave.scout.travelBudget == nil
            and recalledCarSave.scout.legs == 0
            and recalledCar.scout.travelBudget.phase == "outbound"
            and recalledCar.scout.legs == 180,
        "a car's authoritative home-leg change releases only its outbound allowance")
    expedition.current().suspended = true
    check(expedition.reset(), "schema-six restart fixture resets safely")
    check(expedition.restore(recalledCarSave),
        "a recalled car with a former outbound allowance remains restorable")
    expedition.current().suspended = true
    check(expedition.reset(), "the home-leg budget fixture releases its slot")
    function testLegacyCarPhase(phase)
        local searchCarSave = {}
        for key, value in pairs(earlySaved) do searchCarSave[key] = value end
        searchCarSave.schema = 6
        searchCarSave.scout = {}
        for key, value in pairs(earlySaved.scout) do
            searchCarSave.scout[key] = value
        end
        searchCarSave.scout.phase = phase
        searchCarSave.scout.travelBudget = nil
        searchCarSave.scout.travelMode = "drive"
        searchCarSave.scout.road = nil
        searchCarSave.scout.search = {}
        for key, value in pairs(earlySaved.scout.search) do
            searchCarSave.scout.search[key] = value
        end
        searchCarSave.scout.search.startedHour = nil
        searchCarSave.scout.search.endReason = nil
        searchCarSave.scout.vehicle = {}
        for key, value in pairs(carSave.scout.vehicle) do
            searchCarSave.scout.vehicle[key] = value
        end
        searchCarSave.scout.vehicle.state = phase
        searchCarSave.scout.vehicle.leg = "home"
        check(expedition.restore(searchCarSave)
                and expedition.current().scout.search.startedHour == nil
                and expedition.current().scout.search.endReason
                    == "legacy_car_return",
            "old unstarted Search car recall restores at " .. phase)
        expedition.current().suspended = true
        check(expedition.reset(), "old car recall fixture resets at " .. phase)
    end
    testLegacyCarPhase("boarding_home")
    testLegacyCarPhase("driving_home")
    testLegacyCarPhase("parking_home")
    testLegacyCarPhase("home_wait")
    carSave.scout.vehicle.seats.delta = 1
    check(expedition.restore(carSave)
            and expedition.current().scout.vehicle == nil
            and expedition.current().scout.travelMode == "straight"
            and expedition.current().vehicleRestoreIssue ~= nil,
        "invalid car subrecord degrades to walking without losing the mission")
    expedition.current().suspended = true
    check(expedition.reset(), "invalid car fixture resets safely")
end

reserve.x, reserve.y = 23, 20
local readyStarted, delayedRoad = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road" })
check(readyStarted == true, "the delayed-road-data probe starts")
delayedRoad.scout.roadRoute = nil
local planCalls = 0
SC.ExpeditionRoute.plan = function()
    planCalls = planCalls + 1
    return nil, "DATA_NOT_READY"
end
scoutClock = scoutClock + 1000
expedition.pulse()
check(delayedRoad.technicalIssue == nil
        and delayedRoad.scout.trailReturn ~= true
        and delayedRoad.scout.nextRoadRestartAt == scoutClock + 1000
        and planCalls == 1,
    "missing street data waits instead of terminating or switching to trail")
scoutClock = scoutClock + 500
expedition.pulse()
check(planCalls == 1, "road restart throttles a transient map-data retry")
SC.ExpeditionRoute.plan = savedRoadPlan
scoutClock = scoutClock + 1000
expedition.pulse()
check(delayedRoad.scout.roadRoute ~= nil
        and delayedRoad.scout.nextRoadRestartAt == nil
        and delayedRoad.scout.lastRoadFailure == nil,
    "road restart resumes when native street data becomes ready")
reserve.x = player.x + 3
check(expedition.finishAtPlayer(player),
    "the recovered road probe releases its leader")
reserve.x, reserve.y = 23, 20
worldHour = 1500
local timedStarted, timedRoad = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 190, y = 20, z = 0 },
        travelMode = "road", turnHomeAfterHours = 0.25 })
check(timedStarted == true, "the timed map-readiness probe starts")
timedRoad.scout.roadRoute = nil
SC.ExpeditionRoute.plan = function() return nil, "DATA_NOT_READY" end
worldHour = 1500.3
scoutClock = scoutClock + 1000
expedition.pulse()
check(timedRoad.scout.phase == "inbound"
        and timedRoad.scout.endReason == "return_time_reached"
        and timedRoad.technicalIssue == nil,
    "return time still takes effect while street data is unavailable")
SC.ExpeditionRoute.plan = savedRoadPlan
reserve.x = player.x + 3
check(expedition.finishAtPlayer(player),
    "the timed map-readiness probe releases its leader")

;(function()
local oldPosition = SC.GameplayUtil.position
local oldGridSquare = SC.GameplayUtil.gridSquare
local oldTopology = SC.Topology
local oldReserveZ = reserve.getZ
local oldReserveSquare = reserve.getCurrentSquare
SC.GameplayUtil.position = function(value)
    return value.x, value.y, value.z or 0
end
SC.GameplayUtil.gridSquare = function(x, y, z)
    if z == 0 then
        return { x = x, y = y, z = z,
            stairs = (x >= 26 and x <= 28)
                and (y == 20 or y == 23) }
    end
    if z == 1 and x == 29 and (y == 20 or y == 23) then
        return { x = x, y = y, z = z }
    end
    return nil
end
SC.Topology = { squareHasStairs = function(square)
    return square.stairs == true
end }
function reserve:getZ() return self.z or 0 end
function reserve:getCurrentSquare()
    return { x = self.x, y = self.y, z = self.z,
        getRoom = function() return nil end }
end
reserve.x, reserve.y, reserve.z = 29, 21, 0
local descentStarted, descentMission = expedition.start(
    { { id = "delta", actor = reserve } },
    { kind = "scout", destination = { x = 80, y = 20, z = 0 },
        travelMode = "straight" })
check(descentStarted, "the stair retry probe starts")
reserve.x, reserve.z = 42, 1
descentMission.scout.lastPlanAt = scoutClock
for _ = 1, 90 do
    expedition.pulse()
    if descentMission.scout.descent then break end
end
check(descentMission.scout.descent and descentMission.scout.descent.landing.y == 20
        and descentMission.scout.phase == "outbound" and descentMission.scout.destination.x == 80,
    "straight outbound travel from upper-floor packing chooses a local stair without arriving at the destination")
descentMission.scout.descent = nil
expedition.clearRouteWaypoint(reserve)
reserve.x = 29
descentMission.scout.phase = "inbound"
descentMission.scout.search = {}
descentMission.scout.returnIndex = 1
descentMission.scout.lastPlanAt = scoutClock
for _ = 1, 45 do
    expedition.pulse()
    if descentMission.scout.descent ~= nil then break end
end
local firstDescent = descentMission.scout.descent
check(firstDescent ~= nil and firstDescent.landing.y == 20
        and descentMission.scout.returnIndex == 1,
    "the closest stair is chosen without consuming the ground return waypoint")
descentMission.scout.lastStalledTarget = {
    x = firstDescent.landing.x, y = firstDescent.landing.y, z = 1,
}
for _ = 1, 90 do
    expedition.pulse()
    if descentMission.scout.descent ~= nil
        and descentMission.scout.descent.key ~= firstDescent.key then break end
end
check(descentMission.scout.descent ~= nil
        and descentMission.scout.descent.landing.y == 23
        and descentMission.scout.descentRejected[firstDescent.key] == true
        and descentMission.technicalIssue == nil,
    "a stalled descent rotates to the other loaded staircase")
local blockedDescent = descentMission.scout.descent
descentMission.technicalIssue = { reason = "scout_stall_replan_limit" }
expedition.pulse()
check(descentMission.technicalIssue == nil
        and descentMission.scout.descent == nil
        and descentMission.scout.returnIndex == 1
        and descentMission.scout.descentRejected[blockedDescent.key] == true
        and descentMission.scout.returnRetryAt > scoutClock,
    "an old inbound route hold resets its blocked stair without losing the return trail")
scoutClock = scoutClock + 3001
for _ = 1, 90 do
    expedition.pulse()
    if descentMission.scout.descent ~= nil then break end
end
check(descentMission.scout.descent ~= nil
        and descentMission.scout.descent.key ~= blockedDescent.key
        and descentMission.technicalIssue == nil,
    "an inbound route retry plans a different loaded stair")
descentMission.scout.replans = 5
descentMission.scout.bestDistanceToWaypoint = 0
descentMission.scout.lastProgressAt = scoutClock - 31000
descentMission.scout.waypointStagedAt = scoutClock - 31000
descentMission.routeWaypoint = { x = 50, y = 20, z = 1 }
expedition.pulse()
check(descentMission.technicalIssue == nil
        and descentMission.routeWaypoint == nil
        and descentMission.scout.descent == nil
        and descentMission.scout.returnRetryAt > scoutClock,
    "repeated upstairs return stalls release the route for another attempt")
-- Recovery is bounded: a squad that cannot get home holds and asks for
-- orders instead of retrying forever.
local function driveUntilStuck()
    for _ = 1, 8 do
        if descentMission.scout.pause ~= nil then break end
        scoutClock = scoutClock + 3001
        descentMission.technicalIssue = { reason = "scout_stall_replan_limit" }
        expedition.pulse()
    end
    return descentMission.scout.pause
end
local stuckPause = driveUntilStuck()
check(stuckPause ~= nil and stuckPause.reason == "return_route_stuck"
        and stuckPause.mode == "awaiting_orders"
        and descentMission.scout.returnRecoveryCount == 4
        and descentMission.technicalIssue == nil,
    "an inbound squad stops after four fresh routes and waits for orders")
check(stuckPause.reported == true and stuckPause.hazard.x == reserve.x
        and stuckPause.hazard.y == reserve.y,
    "the stalled squad radios where it is stuck")
scoutClock = scoutClock + 60000
expedition.pulse()
check(descentMission.scout.pause == stuckPause
        and descentMission.scout.returnRecoveryCount == 4,
    "a held return makes no further attempt on its own")
check(expedition.export().scout.pause == nil,
    "the stalled-return hold is not saved, so a reload starts fresh")
local stuckAnswer = expedition.sendRadioOrder(player,
    "expedition_decision", "push_on")
check(stuckAnswer == true and descentMission.scout.pause == nil
        and descentMission.scout.returnRecoveryCount == 1
        and descentMission.scout.returnRetryAt > scoutClock,
    "a radio answer starts one fresh attempt with a new budget")
local arrivalPause = driveUntilStuck()
local playerX = player.x
player.x = playerX + 200
expedition.pulse()
check(descentMission.scout.pause == arrivalPause,
    "a held squad stays put while the player is away")
-- A camp-launched squad met outside camp cannot hand off there, so the
-- arrival must restart its route instead.
local groundGetZ, savedBaseLife = player.getZ, SC.BaseLife
descentMission.homeBaseId = "camp:stuck"
SC.BaseLife = { active = function() return { id = "camp:stuck" } end,
    isInside = function() return false end }
player.x, player.z = playerX, 1
function player:getZ() return 1 end
expedition.pulse()
check(arrivalPause ~= nil and descentMission.scout.pause == nil
        and descentMission.scout.returnRecoveryCount == 1,
    "the player reaching a held squad's floor grants one fresh attempt")
local standingPause = driveUntilStuck()
scoutClock = scoutClock + 60000
expedition.pulse()
check(standingPause ~= nil and descentMission.scout.pause == standingPause,
    "a player who simply stays beside a held squad does not loop its retries")
player.z, player.getZ = nil, groundGetZ
SC.BaseLife, descentMission.homeBaseId = savedBaseLife, nil
descentMission.routeWaypoint = { x = reserve.x, y = reserve.y, z = 1 }
expedition.noteRouteWaypointArrived(reserve)
check(descentMission.scout.returnRecoveryCount == nil,
    "reaching a waypoint resets the recovery budget")
descentMission.scout.search = nil
reserve.x, reserve.y = player.x + 3, player.y
local playerGetZ = player.getZ
function player:getZ() return 0.6 end
reserve.z = 0.5
local midStairs, midStairsReason = expedition.finishAtPlayer(player)
check(midStairs == false and midStairsReason == "return_member_not_assembled",
    "a squad member still on the stairs has not assembled")
reserve.z = 0
check(expedition.finishAtPlayer(player),
    "a player standing on the stairs meets a squad settled on the floor below")
player.getZ = playerGetZ
reserve.z = nil
reserve.getZ = oldReserveZ
reserve.getCurrentSquare = oldReserveSquare
SC.GameplayUtil.position = oldPosition
SC.GameplayUtil.gridSquare = oldGridSquare
SC.Topology = oldTopology
end)()

-- A return trail is horizontal for waypoint selection, but physical arrival
-- still requires the leader to stand on that waypoint's floor. Cross-floor
-- returns stage adjacent stairs even when the ground trail lies far away.
;(function()
    local oldPosition = SC.GameplayUtil.position
    SC.GameplayUtil.position = function(value)
        return value.x, value.y, value.z or 0
    end
    local traveller = actorAt(100, 100)
    traveller.z = 2
    function traveller:getZ() return self.z end
    local trail = {
        { x = 0, y = 100, z = 0 },
        { x = 40, y = 100, z = 0 },
        { x = 90, y = 100, z = 0 },
    }
    for _, floor in ipairs({ -1, 0, 1, 2 }) do
        traveller.z = floor
        check(expedition._reachedTrailReturnIndexForTests(traveller, trail) == 3,
            "return fallback chooses the nearest trail point from floor "
                .. tostring(floor))
    end
    traveller.x, traveller.z = 90, 1
    check(expedition._reachedTrailReturnIndexForTests(traveller, trail) == 3,
        "standing directly above a ground waypoint does not consume it")
    traveller.z = 0
    check(expedition._reachedTrailReturnIndexForTests(traveller, trail) == 2,
        "the same waypoint is consumed only after reaching its floor")
    traveller.z = 0.188
    check(expedition._reachedTrailReturnIndexForTests(traveller, trail) == 3,
        "a fractional stair height cannot consume the ground waypoint")
    check(expedition._validPointForTests({ x = 110, y = 100, z = -1 }),
        "internal stair waypoints admit basement floors")

    local oldGridSquare = SC.GameplayUtil.gridSquare
    local oldSquareFree = SC.GameplayUtil.isSquareFree
    local oldTopology = SC.Topology
    local squares = {}
    local function seed(x, y, z, stairs)
        local key = tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)
        squares[key] = { x = x, y = y, z = z, stairs = stairs == true }
    end
    local function stair(exitX, lowerZ)
        seed(exitX, 100, lowerZ, false)
        for offset = 1, 3 do seed(exitX + offset, 100, lowerZ, true) end
        seed(exitX + 4, 100, lowerZ + 1, false)
    end
    stair(100, 1)
    stair(105, 0)
    stair(110, -1)
    seed(104, 100, 0, false)
    SC.GameplayUtil.gridSquare = function(x, y, z)
        return squares[tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)]
    end
    SC.GameplayUtil.isSquareFree = function() return true end
    SC.Topology = { squareHasStairs = function(square)
        return square.stairs == true
    end }
    local function staged(scout, actor, goal, now)
        for _ = 1, 45 do
            local point, reason = expedition._stairTransitionTargetForTests(
                scout, actor, goal, now)
            if reason ~= "planning" then return point end
        end
        return nil
    end
    local ground = { x = 0, y = 100, z = 0 }
    local scout = { returnIndex = 3 }
    traveller.x, traveller.y, traveller.z = 104.5, 100.5, 2
    local nextPoint = staged(
        scout, traveller, ground, 1000)
    check(nextPoint.z == 1 and scout.descent.fromZ == 2
            and scout.descent.toZ == 1 and scout.returnIndex == 3,
        "second-storey return stages a nearby 2-to-1 stair crossing")
    traveller.x, traveller.z = 100.5, 1
    nextPoint = staged(
        scout, traveller, ground, 1100)
    check(nextPoint.z == 1 and nextPoint.x == 109
            and scout.descent.fromZ == 1 and scout.descent.toZ == 0
            and scout.returnIndex == 3,
        "reaching floor one stages the next landing without advancing the trail")
    traveller.x = 109.5
    nextPoint = staged(
        scout, traveller, ground, 1200)
    check(nextPoint.z == 0 and nextPoint.x == 105,
        "the second adjacent crossing leads to the ground floor")
    traveller.x, traveller.z = 105.5, 0.188
    nextPoint = staged(scout, traveller, ground, 1250)
    check(nextPoint.z == 0 and nextPoint.x == 105
            and scout.returnIndex == 3,
        "the stair exit remains the goal until the leader is off the slope")
    traveller.x, traveller.z = 105.5, 0
    nextPoint = staged(
        scout, traveller, ground, 1300)
    check(nextPoint == ground and scout.descent.toZ == 0
            and scout.returnIndex == 3,
        "the ground trail resumes while retaining the squad stair exit")
    traveller.x = 109.5
    nextPoint = staged(scout, traveller, ground, 1350)
    check(nextPoint == ground and scout.descent == nil
            and scout.followerDescent ~= nil
            and scout.followerDescent.exit.x == 105
            and scout.followerDescent.clearance.x == 104,
        "the leader retains a clear tile beyond the stair exit for the squad tail")
    scout = { returnIndex = 3 }
    traveller.x, traveller.z = 110.5, -1
    nextPoint = staged(
        scout, traveller, ground, 1400)
    check(nextPoint.z == 0 and nextPoint.x == 114
            and scout.descent.fromZ == -1 and scout.descent.toZ == 0,
        "a basement return stages ascent to the adjacent ground landing")
    traveller.x, traveller.z = 114.5, 0
    nextPoint = staged(
        scout, traveller, ground, 1500)
    check(nextPoint == ground and scout.descent.toZ == 0
            and scout.returnIndex == 3,
        "basement ascent restores the distant ground target without skipping it")
    local gridReads = 0
    SC.GameplayUtil.gridSquare = function(x, y, z)
        gridReads = gridReads + 1
        return { x = x, y = y, z = z, stairs = false }
    end
    traveller.x, traveller.z = 300, 2
    local _, pending = expedition._stairTransitionTargetForTests(
        { returnIndex = 3 }, traveller, ground, 1600)
    check(pending == "planning" and gridReads <= 272,
        "a no-stair scan spends at most one bounded square-read slice per pulse")
    SC.GameplayUtil.gridSquare = oldGridSquare
    SC.GameplayUtil.isSquareFree = oldSquareFree
    SC.GameplayUtil.position = oldPosition
    SC.Topology = oldTopology
end)()

-- A follower stalled at the ground-floor stair exit must get a fresh route
-- while the returning leader waits; this cannot depend on a save reload.
;(function()
    local escort = actorAt(player.x + 3, player.y)
    function escort:getCurrentSquare()
        return squareFor(math.floor(self.x), math.floor(self.y))
    end
    actors.escort = escort
    actorRuntimes.escort = {}
    reserve.x, reserve.y = player.x + 3, player.y
    local startedReturn, returning = expedition.start({
        { id = "delta", actor = reserve },
        { id = "escort", actor = escort },
    }, { kind = "scout", destination = { x = 80, y = 20, z = 0 } })
    check(startedReturn == true, "the straggler return probe starts")
    returning.scout.phase = "inbound"
    returning.scout.search = {}
    returning.scout.returnRetryAt = scoutClock + 30000
    returning.routeWaypoint = { x = player.x, y = player.y, z = 0 }
    escort.y = player.y + 15
    local oldCancel = SC.Navigation.cancel
    local oldRefresh = SC.Navigation.shouldRefreshExpeditionRegroup
    local oldRequest = SC.Navigation.request
    local oldPositioning = SC.Positioning
    local retries, releases, regroupRequests = 0, 0, 0
    local refreshAllowed, refreshChecks = false, 0
    SC.Navigation.shouldRefreshExpeditionRegroup = function(actor, lead)
        if actor ~= escort or lead ~= reserve then return false end
        refreshChecks = refreshChecks + 1
        return refreshAllowed
    end
    SC.Navigation.cancel = function(actor, reason)
        if actor == escort and reason == "expedition_straggler_retry" then
            retries = retries + 1
        end
        return true
    end
    SC.Navigation.request = function(actor, target, mode, options)
        if actor == escort and target.x == player.x + 1
            and mode == "walk" and options.action == "regroup"
            and options.player == reserve and options.formationMode == "stair_rejoin" then
            regroupRequests = regroupRequests + 1
        end
        return true
    end
    SC.Positioning = {
        releaseActor = function(actor)
            if actor == escort then releases = releases + 1 end
        end,
        formationTarget = function(actor, lead, commands)
            check(actor == escort and lead == reserve
                    and commands.order == "regroup",
                "only the stuck returning follower gets a fresh regroup target")
            return squareFor(player.x + 1, player.y), { mode = "stair_rejoin" }
        end,
    }
    expedition.pulse()
    check(returning.cohesionHold ~= nil and retries == 0,
        "the leader waits before resetting a distant moving follower")
    scoutClock = scoutClock + 9000
    expedition.pulse()
    check(retries == 0 and releases == 0 and regroupRequests == 0,
        "a stationary follower in native climb does not have navigation or formation cancelled")
    for _ = 1, 4 do
        scoutClock = scoutClock + 1000
        expedition.pulse()
    end
    check(refreshChecks == 1, "blocked regroup does not probe native movement on every pulse")
    refreshAllowed = true
    scoutClock = scoutClock + 9000
    expedition.pulse()
    check(retries == 0 and releases == 1 and regroupRequests == 1
            and returning.technicalIssue == nil,
        "a stale grounded stair approach gets a fresh same-leader route without losing navigation state")
    expedition.pulse()
    check(releases == 1 and regroupRequests == 1,
        "the straggler route refresh keeps its eight-second cooldown")
    refreshAllowed = false
    for _ = 1, 3 do
        scoutClock = scoutClock + 9000
        expedition.pulse()
    end
    check(retries == 0 and releases == 1 and regroupRequests == 1 and returning.cohesionHold,
        "a stationary failed regroup stays with its navigation owner instead of repeatedly resetting")
    escort.y = player.y
    expedition.pulse()
    check(returning.cohesionHold == nil,
        "the returning leader resumes once the follower rejoins")
    SC.Navigation.cancel = oldCancel
    SC.Navigation.shouldRefreshExpeditionRegroup = oldRefresh
    SC.Navigation.request = oldRequest
    SC.Positioning = oldPositioning
    returning.scout.search = nil
    check(expedition.finishAtPlayer(player),
        "the straggler return probe releases the assembled team")
    actors.escort = nil
    actorRuntimes.escort = nil
end)()

;(function()
    local oldBase = SC.BaseLife
    local camp = { id = "camp:return", core = {
        x = player.x, y = player.y, z = 0 } }
    SC.BaseLife = {
        active = function() return camp end,
        isInside = function(actor)
            return math.abs(actor.x - camp.core.x) <= 1
                and math.abs(actor.y - camp.core.y) <= 1
        end,
    }
    reserve.x, reserve.y = player.x + 3, player.y
    local started, returning = expedition.start(
        { { id = "delta", actor = reserve } },
        { kind = "search", destination = {
            x = player.x + 60, y = player.y, z = 0 },
            request = { category = "useful", quantity = 1 } })
    check(started == true and returning.homeBaseId == camp.id
            and returning.scout.returnPoint.x == camp.core.x,
        "a camp-launched search records the camp as its return point")
    returning.scout.phase = "awaiting_player"
    local released, blocked = expedition.finishAtPlayer(player)
    check(released == false and blocked == "return_to_camp_for_delivery"
            and expedition.current() == returning,
        "meeting the player outside camp keeps the return view and itinerary")
    reserve.x, reserve.y = camp.core.x, camp.core.y
    check(expedition.finishAtPlayer(player) == true,
        "the team can hand off the view once it reaches camp")

    local startedWalkIn, walkIn = expedition.start(
        { { id = "delta", actor = reserve } },
        { kind = "search", destination = {x = player.x + 60, y = player.y, z = 0},
            request = {category = "useful", quantity = 1} })
    check(startedWalkIn, "the marked camp walk-in fixture launches")
    walkIn.scout.phase, walkIn.scout.returnIndex = "inbound", 0
    walkIn.routeWaypoint = {x = player.x + 1, y = player.y, z = 0}
    walkIn.scout.lastProgressAt, walkIn.scout.waypointStagedAt = scoutClock, scoutClock
    reserve.x, reserve.y = camp.core.x - 6, camp.core.y
    expedition.pulse()
    check(expedition.current() == walkIn and walkIn.scout.phase == "inbound",
        "the walk-in waits until the returning leader reaches the marked camp")
    SC.BaseLife.isInside = function(actor)
        return math.abs(actor.x - camp.core.x) <= 8 and actor.y == camp.core.y
    end
    expedition.pulse()
    check(expedition.current() == nil and expedition.lastOutcome() == "returned",
        "a final approach inside camp releases the crew while a nearby waypoint is still pending")
    SC.BaseLife = oldBase
end)()

-- The exact item transaction is covered by expedition_integration_harness;
-- this checks the expedition owner's save boundary and the next launch.
;(function()
    local function copyValue(value)
        if type(value) ~= "table" then return value end
        local result = {}
        for key, child in pairs(value) do result[key] = copyValue(child) end
        return result
    end
    SC.ExpeditionIntegration = {
        valid = function(value)
            return type(value) == "table" and value.version == 1
                and type(value.tripId) == "string"
        end,
        copy = copyValue,
    }
    local oldDebrief = copyValue(searchDebrief)
    local exact = oldDebrief.acquisitions[1]
    local pending = { version = 1, tripId = "prior-trip",
        requested = 1, restock = false, members = {},
        items = { { id = exact.id, itemType = exact.itemType,
            stored = false, returned = true,
            finderName = "Earlier finder", carrierName = "Earlier carrier",
            reason = "matching_storage_full" } } }
    oldDebrief.integration = copyValue(pending)
    local saved = { schema = 2, state = "idle", slotSqlId = 2,
        debrief = oldDebrief, deliveries = { pending } }
    check(expedition.restore(saved) == true
            and expedition.lastDebrief().integration.tripId == "prior-trip",
        "an unfinished exact delivery and its debrief restore together")
    local roundTrip = expedition.export()
    check(roundTrip.deliveries[1].items[1].reason
            == "matching_storage_full"
            and roundTrip.debrief.integration.items[1].id == exact.id,
        "pending item status remains in an idle save")
    local nextStarted = expedition.start({ { id = "delta", actor = reserve } },
        { kind = "scout", destination = { x = 80, y = 20, z = 0 } })
    local nextSave = expedition.export()
    check(nextStarted == true and nextSave.deliveries[1].tripId
            == "prior-trip" and nextSave.debrief.integration.tripId
            == "prior-trip",
        "a subsequent expedition preserves the earlier debrief and delivery")

    -- Unfinished deliveries must never lock out the next expedition.
    reserve.x, reserve.y = player.x + 1, player.y
    check(expedition.finishAtPlayer(player) == true,
        "the follow-up scout hands the view back")
    local settled = {}
    SC.ExpeditionIntegration.settle = function(record)
        return settled[record.tripId] == true
    end
    local full = {}
    for index = 1, 32 do
        full[index] = { version = 1, tripId = "old-" .. index, requested = 1,
            restock = false, members = {}, items = {} }
    end
    check(expedition.restore({ schema = 2, state = "idle", slotSqlId = 2,
            deliveries = full }) == true,
        "a full list of unfinished deliveries restores")
    local fullStarted, fullMission = expedition.start(
        { { id = "delta", actor = reserve } },
        { kind = "scout", destination = { x = 80, y = 20, z = 0 } })
    check(fullStarted == true,
        "a full delivery list does not refuse the next expedition")
    fullMission.integration = { version = 1, tripId = "newest", requested = 1,
        restock = false, members = {}, items = {} }
    reserve.x, reserve.y = player.x + 1, player.y
    check(expedition.finishAtPlayer(player) == true,
        "the expedition returns with its own delivery record")
    local afterReturn = expedition.export()
    check(#afterReturn.deliveries == 32
            and afterReturn.deliveries[1].tripId == "old-2"
            and afterReturn.deliveries[32].tripId == "newest",
        "the oldest unfinished delivery makes room for the newest")
    settled["old-7"] = true
    local afterSettle = expedition.export()
    local stillListed = false
    for _, record in ipairs(afterSettle.deliveries) do
        if record.tripId == "old-7" then stillListed = true end
    end
    check(#afterSettle.deliveries == 31 and not stillListed,
        "a delivery that can no longer finish leaves the list")
end)()

-- A nearby bank can need a long road and two off-road connectors. Count
-- actual successful local arrivals across both directions, including reloads.
;(function()
    local oldPlan, oldFind, oldSenses, oldBase = SC.ExpeditionRoute.plan,
        SC.Navigation.findPath, SC.Senses.cached, SC.BaseLife
    local oldSquare, oldWorld = reserve.getCurrentSquare, getWorld
    function reserve:getCurrentSquare()
        return squareFor(math.floor(self.x), math.floor(self.y))
    end
    function getWorld()
        return { getCell = function()
            return { getGridSquare = function(_, x, y, z)
                if z == 0 then return squareFor(x, y) end
            end }
        end }
    end
    SC.Senses.cached = function(actor)
        return { valid = true, time = scoutClock,
            origin = { square = actor:getCurrentSquare() },
            scannedSquares = 12, scanComplete = true,
            scanDiscoveryComplete = true, scanVisualComplete = true,
            nativeDiscovery = { complete = true, freshComplete = true },
            threats = {} }
    end
    SC.Navigation.findPath = function(source, target)
        local path, x, y = { source }, source.x, source.y
        while x ~= target.x or y ~= target.y do
            if x ~= target.x then x = x + (target.x > x and 1 or -1)
            else y = y + (target.y > y and 1 or -1) end
            path[#path + 1] = squareFor(x, y)
        end
        return path
    end
    SC.ExpeditionRoute.plan = function(actor, goal)
        return { points = { { x = actor.x, y = 140 },
                { x = goal.x, y = 140 } },
            index = 1, fingerprint = "long-nearby-road", roadLength = 80,
            goal = { x = goal.x, y = goal.y, z = goal.z } }
    end
    reserve.x, reserve.y, player.x, player.y = 23, 20, 20, 20
    local began, active = expedition.start(
        { { id = "delta", actor = reserve } },
        { kind = "scout", destination = { x = 103, y = 20, z = 0 },
            travelMode = "road" })
    check(began and active.scout.extended
            and active.scout.travelBudget.limit >= 672,
        "an 80-tile direct trip budgets its actual 320-tile road and connectors")
    local arrivals, returned, reloaded, outboundLegs = 0, false, false, 0
    for _ = 1, 280 do
        scoutClock = scoutClock + 2000
        expedition.pulse()
        active = expedition.current()
        if active == nil then returned = true break end
        check(active.technicalIssue == nil and active.scout.pause == nil,
            "accepted long-road progress never enters a technical hold")
        if active.scout.phase == "inbound" and not reloaded then
            local saved = expedition.export()
            check(saved.scout.legs == 0,
                "turning home does not spend the outbound leg count again")
            check(expedition.prepareReset() and expedition.reset()
                    and expedition.restore(saved) and expedition.pulse(),
                "the new per-direction budget survives return-route reconstruction")
            active, reloaded = expedition.current(), true
        end
        if active.routeWaypoint then
            reserve.x, reserve.y = active.routeWaypoint.x, active.routeWaypoint.y
            check(expedition.noteRouteWaypointArrived(reserve),
                "the long-road fixture completes an accepted local waypoint")
            arrivals = arrivals + 1
            if active.scout.phase == "outbound" then
                outboundLegs = active.scout.legs
            end
        end
    end
    check(returned and reloaded and arrivals > 64 and outboundLegs > 32
            and expedition.lastOutcome() == "returned",
        "a short direct trip completes more than 64 real round-trip legs")

    reserve.x, reserve.y = 23, 20
    began, active = expedition.start({ { id = "delta", actor = reserve } },
        { kind = "scout", destination = { x = 103, y = 20, z = 0 },
            travelMode = "road" })
    check(began, "the legacy-cap recovery fixture starts")
    -- Model an old descriptor and its live technical hold at the exact old cap.
    active.scout.phase, active.scout.travelBudget = "inbound", nil
    active.scout.legs, active.scout.returnIndex = 64, 0
    active.scout.road.phase = "inbound"
    active.scout.road.goal = { x = 20, y = 20, z = 0 }
    reserve.x = 103
    local legacy = expedition.export()
    check(expedition.prepareReset() and expedition.reset()
            and expedition.restore(legacy) and expedition.pulse(),
        "a legacy inbound descriptor at 64 legs remains accepted")
    active = expedition.current()
    active.scout.travelBudget, active.scout.legs = nil, 64
    active.technicalIssue = { reason = "scout_leg_limit" }
    expedition.pulse()
    check(active.technicalIssue == nil and active.scout.legs == 0
            and active.scout.travelBudget.phase == "inbound"
            and active.scout.travelBudget.limit > 256,
        "an old leg-limit hold receives one bounded remaining-journey allowance")
    local savedLimit = active.scout.travelBudget.limit
    active.scout.legs = savedLimit
    expedition.clearRouteWaypoint(reserve)
    scoutClock = scoutClock + 2000
    expedition.pulse()
    check(active.scout.pause and active.scout.pause.reason == "return_route_stuck"
            and active.scout.legs == savedLimit,
        "exhausting a new inbound budget holds for orders instead of replanning forever")
    local exhausted = expedition.export()
    check(expedition.prepareReset() and expedition.reset()
            and expedition.restore(exhausted) and expedition.pulse(),
        "the exact exhausted allowance survives save/load")
    active = expedition.current()
    expedition.pulse()
    scoutClock = scoutClock + 60000
    expedition.pulse()
    check(active.scout.legs == savedLimit
            and active.scout.travelBudget.limit == savedLimit
            and active.scout.pause ~= nil and active.scout.stalledReturnRecovery == nil,
        "reload does not silently replenish an exhausted direction")
    check(expedition.sendRadioOrder(player, "expedition_decision", "push_on")
            and active.scout.legs == 0 and active.scout.pause == nil
            and active.scout.returnRecoveryCount == 1,
        "an acknowledged player order grants a fresh bounded return allowance")
    local renewedLimit = active.scout.travelBudget.limit
    active.scout.legs = renewedLimit - 1
    active.routeWaypoint = { x = reserve.x, y = reserve.y, z = 0 }
    check(expedition.noteRouteWaypointArrived(reserve)
            and active.scout.travelBudget.limit == renewedLimit
            and active.scout.legs == renewedLimit,
        "a completed short leg resets stall recovery but never renews the overall budget")
    scoutClock = scoutClock + 3001
    expedition.pulse()
    check(active.scout.pause ~= nil,
        "even successful looping local legs eventually require new player orders")
    local malformed = expedition.export()
    check(expedition.prepareReset() and expedition.reset(),
        "the budget-validation fixture releases its slot")
    malformed.scout.legs = malformed.scout.travelBudget.limit + 1
    check(not expedition.restore(malformed),
        "a saved counter beyond its validated budget is rejected")
    malformed.scout.legs = 0
    malformed.scout.travelBudget.limit = 4097
    check(not expedition.restore(malformed),
        "unbounded saved travel allowances fail closed")
    malformed.scout.travelBudget.limit = savedLimit
    malformed.scout.travelBudget.phase = "outbound"
    check(not expedition.restore(malformed),
        "a saved allowance for a different direction fails closed")
    malformed.scout.phase = "outbound"
    malformed.scout.road.phase = "outbound"
    malformed.scout.road.goal = malformed.scout.destination
    malformed.scout.travelBudget.phase = "inbound"
    malformed.scout.vehicle = true
    check(not expedition.restore(malformed),
        "an unexpected scalar car field cannot throw while rejecting an invalid allowance")
    malformed.scout.vehicle = nil
    malformed.scout.travelBudget = nil
    malformed.scout.legs = 257
    check(not expedition.restore(malformed),
        "legacy descriptors retain their original strict counter bounds")

    reserve.x, reserve.y = 23, 20
    began, active = expedition.start({ { id = "delta", actor = reserve } },
        { kind = "search", destination = { x = 103, y = 20, z = 0 },
            request = { category = "construction", quantity = 1 },
            travelMode = "straight" })
    check(began, "the outbound budget-exhaustion fixture starts")
    active.scout.legs = active.scout.travelBudget.limit
    scoutClock = scoutClock + 2000
    expedition.pulse()
    local turned = expedition.export()
    check(active.scout.phase == "inbound" and active.scout.legs == 0
            and active.technicalIssue == nil
            and turned.scout.search.endReason == "scout_leg_limit",
        "exhausting outbound legs recalls the squad with an unspent return allowance")
    check(expedition.prepareReset() and expedition.reset()
            and expedition.restore(turned) and expedition.pulse(),
        "a budget recall before the search starts remains restorable")
    check(expedition.finishAtPlayer(player),
        "the recalled budget fixture safely hands back its native view")
    SC.ExpeditionRoute.plan, SC.Navigation.findPath, SC.Senses.cached,
        SC.BaseLife = oldPlan, oldFind, oldSenses, oldBase
    reserve.getCurrentSquare, getWorld = oldSquare, oldWorld
end)()

-- A generic ground return needs alternate path evidence before leaving Hold.
;(function()
    local U, clock = SC.GameplayUtil, scoutClock
    local oldPosition, oldSquare, oldFree, oldSee = U.position, U.gridSquare, U.isSquareFree, U.canSee
    local oldCurrent, oldNav, oldSenses, oldPerformance = reserve.getCurrentSquare,
        SC.Navigation, SC.Senses, SC.Performance
    local squares = {}
    local function square(x)
        squares[x] = { x = x, y = 20, z = 0, getRoom = function() end }
        return squares[x]
    end
    local origin, nextTile, alternative = square(100), square(99), square(94)
    U.position = function(actor) if actor then return actor.x, actor.y, actor.z or 0 end end
    U.gridSquare = function(x, y, z) return y == 20 and z == 0 and squares[x] or nil end
    U.isSquareFree, U.canSee = function() return true end, function() return true end
    reserve.getCurrentSquare = function(actor) return squares[actor.x] end
    local slices, begins, frame = 0, 0, 0
    SC.Navigation = {
        beginPathSearch = function(from, into, view, options)
            begins = begins + 1
            check(from == origin and into == alternative and options.nodeBudget == 600
                    and options.alternatives == false,
                "the generic recovery searches only a different exact loaded breadcrumb")
            return { origin, nextTile, alternative }
        end,
        resumePathSearch = function(path, quota)
            slices = slices + 1
            check(quota == 24, "recovery yields to the background navigation quota")
            if slices % 2 == 1 then return "pending" end
            return "complete", path
        end,
    }
    SC.Performance = {
        frameId = function() return frame end,
        claimUnits = function(lane, quota, urgent)
            check(lane == "navigation" and urgent == false, "stalled travel has background priority")
            return quota
        end,
    }
    SC.Senses = { cached = function()
        return { valid = true, scanComplete = true, scanDiscoveryComplete = true,
            scanVisualComplete = true, time = scoutClock, radius = 24, threats = {},
            origin = { x = origin.x, y = origin.y, z = 0, square = origin } }
    end }
    reserve.x, reserve.y = 23, 20
    local began, active = expedition.start({ { id = "delta", actor = reserve } },
        { kind = "scout", destination = { x = 103, y = 20, z = 0 }, travelMode = "straight" })
    check(began, "generic-return fixture starts through the mission controller")
    reserve.x = 100
    local scout = active.scout
    scout.phase, scout.travelBudget.phase = "inbound", "inbound"
    scout.trail, scout.returnIndex, scout.returnRecoveryCount = { origin }, 1, 4
    scout.pause = { reason = "return_route_stuck", mode = "awaiting_orders",
        hazard = { x = 100, y = 20, radius = 1 }, reported = true }
    local function pulseAfter(ms)
        scoutClock, frame = scoutClock + ms, frame + 1
        expedition.pulse()
    end
    pulseAfter(0)
    local recovery = scout.stalledReturnRecovery
    check(recovery and recovery.nextAt == scoutClock + 4000,
        "the first generic recheck waits four seconds")
    pulseAfter(4000)
    check(scout.pause and not active.routeWaypoint and begins == 0 and recovery.nextAt == scoutClock + 8000,
        "without distinct evidence the squad keeps holding and doubles its backoff")
    scout.trail, scout.returnIndex = { alternative, origin }, 2
    pulseAfter(7999)
    check(begins == 0, "new evidence does not bypass the backoff")
    pulseAfter(1)
    expedition.pulse()
    check(begins == 1 and slices == 1 and scout.pause,
        "repeated pulses in one frame never spend a second path slice")
    pulseAfter(1)
    local receipt = expedition.stalledReturnReceiptFor(reserve, alternative)
    check(not scout.pause and active.routeWaypoint.x == alternative.x and receipt and receipt.path[2] == nextTile
            and expedition.stalledReturnReceiptFor(reserve, origin) == nil,
        "the ordinary movement order can receive only its own verified geometry")
    expedition.rejectStalledReturnReceipt(reserve, receipt, "fixture_changed_edge")
    check(scout.pause and recovery.nextAt == scoutClock + 16000 and not active.routeWaypoint,
        "losing the exact native proof returns to Hold and retains backoff")
    -- Put the same failed route back among the candidates. A fresh search is
    -- allowed, but the previously launched square sequence is still rejected.
    scout.trail, scout.returnIndex = { alternative, origin }, 2
    pulseAfter(16000)
    pulseAfter(1)
    pulseAfter(1)
    check(begins == 2 and slices == 4 and scout.pause and not active.routeWaypoint
            and recovery.nextAt == scoutClock + 30000,
        "the same path cannot relaunch and repeated checks saturate at thirty seconds")
    check(expedition.sendRadioOrder(player, "expedition_decision", "hold_position"),
        "the player's acknowledged Hold is accepted while auto-retry is waiting")
    pulseAfter(30000)
    local saved = expedition.export()
    check(begins == 2 and scout.pause.playerHold and saved.scout.returnRouteHold,
        "player Hold disables scheduled checks and is saved explicitly")
    check(expedition.prepareReset() and expedition.reset() and expedition.restore(saved) and expedition.pulse(),
        "an explicit generic Hold restores through the ordinary mission schema")
    pulseAfter(30000)
    local restored = expedition.current()
    check(restored.scout.pause and restored.scout.pause.playerHold and begins == 2,
        "reloading cannot restart an explicit player Hold")
    check(expedition.prepareReset() and expedition.reset(), "generic-return fixture tears down")
    scoutClock, reserve.x = clock, 23
    U.position, U.gridSquare, U.isSquareFree, U.canSee = oldPosition, oldSquare, oldFree, oldSee
    reserve.getCurrentSquare, SC.Navigation, SC.Senses, SC.Performance = oldCurrent, oldNav, oldSenses, oldPerformance
end)()

-- Schema 8 adds manual selection without replaying discovery on resume.
;(function()
    reserve.x,reserve.y=23,20
    local site={id="100:10:110:30",label="Store",knowledge="map_metadata_unconfirmed"}
    local began,active=expedition.start({{id="delta",actor=reserve}},
        {kind="search",destination={x=103,y=20,z=0},site=site,
            request={category="food",quantity=1},travelMode="straight"})
    check(began,"manual-schema fixture starts through the ordinary mission controller")
    active.scout.mapTarget={version=1,kind="search",id=site.id,label="Store",anchor={x=103,y=20,z=0}}
    local saved=expedition.export()
    check(saved.schema==8 and saved.baseSchema==4 and saved.scout.mapTarget.id==site.id,
        "manual missions retain the legacy payload shape under schema 8")
    check(expedition.prepareReset() and expedition.reset(),"schema fixture releases the owned view")
    for _,bad in ipairs({true,12,"bad"}) do
        local okay,accepted=pcall(expedition.restore,{schema=8,baseSchema=4,scout=bad})
        check(okay and not accepted,"malformed schema-8 itineraries fail without throwing")
    end
    local forged={}
    for k,v in pairs(saved) do forged[k]=v end
    forged.scout={}
    for k,v in pairs(saved.scout) do forged.scout[k]=v end
    forged.scout.mapTarget={version=1,kind="search",id="102:10:109:30",label="Other",anchor={x=103,y=20,z=0}}
    check(not expedition.restore(forged),"saved target identity must match the persisted work site")
    for _,phase in ipairs({"outbound","entering_site","searching","inbound"}) do
        saved.scout.phase=phase
        if saved.scout.travelBudget then saved.scout.travelBudget.phase=phase=="inbound" and "inbound" or "outbound" end
        if phase=="searching" or phase=="inbound" then
            saved.scout.search.startedHour=431.25
            saved.scout.search.deadlineHour=432.25
        end
        saved.scout.search.endReason=phase=="inbound" and "quantity_met" or nil
        reserve.x,reserve.y=9000,9000
        check(expedition.restore(saved) and expedition.pulse(),"schema 8 resumes "..phase.." without rechecking current departure range")
        local restored=expedition.export()
        check(restored.schema==8 and restored.scout.mapTarget.id==site.id,
            "schema 8 retains exact target in "..phase)
        check(expedition.prepareReset() and expedition.reset(),"resumed schema fixture tears down")
    end
    reserve.x,reserve.y=23,20
end)()

do
    local function verifyWalkingReturn()
        local previousWorld, previousNav, previousBase = getWorld, SC.Navigation, SC.BaseLife
        local util = SC.GameplayUtil
        local previousFree, previousPosition = util.isSquareFree, util.position
        local actor = actorAt(100, 100)
        local squares = {}
        local function square(x, y)
            local here = { x = x, y = y, z = 0 }
            function here:getRoom() return nil end
            squares[x .. ":" .. y] = here
            return here
        end
        local origin = square(100, 100)
        function actor:getCurrentSquare() return origin end
        local cell = { getGridSquare = function(_, x, y) return squares[x .. ":" .. y] end }
        getWorld = function() return { getCell = function() return cell end } end
        util.position = function(value) return value.x, value.y, value.z or 0 end
        util.isSquareFree = function(value) return not value.blocked end
        local checked = {}
        SC.Navigation = {
            beginPathSearch = function(from, to)
                checked[#checked + 1] = to
                return { from, to }
            end,
            resumePathSearch = function(path) return "complete", path end,
        }
        local target, second, alternate = square(110, 100), square(110, 103), square(110, 97)
        local scout = { phase = "inbound", returnIndex = 1 }
        local history = expedition._walkingReturnLeg(scout, target, 100)
        expedition._rememberReturnStall(history, actor, target, 100)
        expedition._rememberReturnStall(history, actor, second, 200)
        check(expedition._walkingReturnLeg(scout, target, 300) == history,
            "a routine replan retains both failed points on its return leg")
        local leg = expedition._nextScoutLegForTests(actor, target, second, true, nil, scout, history)
        check(leg and leg.x == alternate.x and leg.y == alternate.y
            and #checked == 1 and checked[1] == alternate,
            "the walking planner skips both failed waypoints even when the first is reachable again")
        local sameLeg = expedition._walkingReturnLeg(scout, target, 120100)
        check(sameLeg.failed["110:100:0"] == nil and sameLeg.failed["110:103:0"] ~= nil,
            "failed waypoints expire individually")

        local inside = square(111, 100)
        SC.BaseLife = { isInside = function(value) return value == inside end }
        target.blocked = true
        scout.returnIndex = 0
        local newLeg = expedition._walkingReturnLeg(scout, target, 120200)
        leg = expedition._nextScoutLegForTests(actor, target, nil, true, nil, scout,
            newLeg, { id = "test-camp" })
        check(newLeg ~= history and leg and leg.x == inside.x and leg.y == inside.y,
            "a blocked camp core uses another reachable square inside camp")
        util.isSquareFree, util.position = previousFree, previousPosition
        getWorld, SC.Navigation, SC.BaseLife = previousWorld, previousNav, previousBase
    end
    verifyWalkingReturn()
end

;(function()
    local camp = { id = "flow-camp", core = { x = 25, y = 25, z = 0 } }
    local area = { x1 = 23, y1 = 23, x2 = 28, y2 = 28 }
    SC.BaseLife = {
        active = function() return camp end,
        isInside = function(value)
            if value.x >= area.x1 and value.x < area.x2 + 1
                and value.y >= area.y1 and value.y < area.y2 + 1 then return true, area end
            return false
        end,
    }
    SC.GameplayUtil.position = function(value) return value.x, value.y, value.z or 0 end
    SC.GameplayUtil.sameSquare = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
    SC.Vehicle = { isNativeSeated = function() return false end }
    SC.Registry.isValidId = function(id) return id == "delta" end
    SC.Registry.idOf = function(actor) if actor == reserve then return "delta" end end
    local command = { order = "follow", commandSerial = 22 }
    SC.Commands = {
        peek = function() return command end,
        stayAtExpeditionCamp = function(actor, serial)
            check(actor == reserve and serial == 22, "camp handoff uses the accepted order revision")
            if serial == command.commandSerial then command.order = "stay" end
            return true
        end,
    }
    SC.ExpeditionIntegration.create = function(active)
        return { version = 1, kind = "scout", tripId = active.radioSession, baseId = camp.id,
            restock = active.restockBaseDuty, requested = 0, items = {}, members = {}, campHandoff = true }
    end
    SC.ExpeditionIntegration.refresh = function() end
    local primaryOwns, danger, expireDuringSave = false, false, false
    local flushed, saves, releasings, checkpoint = 0, 0, 0
    local pending, currentDocument
    local settled = {}
    SC.ExpeditionIntegration.settle = function(row) return settled[row.tripId] == true end
    SC.Senses.cached = function()
        return { valid = true, reflexTime = scoutClock, immediateCount = danger and 1 or 0 }
    end
    SCSplitScreenProbe.canReleaseJoinedLeaderAtCamp = function(crew, x, y, z)
        check(#crew == 1 and crew[1] == reserve and x == 25 and y == 25 and z == 0,
            "camp release passes the original exact survivor and arrival square")
        return primaryOwns
    end
    SCSplitScreenProbe.persistCampLeaderSlotForReuse = SCSplitScreenProbe.persistJoinedLeaderSlotForReuse
    SCSplitScreenProbe.releaseJoinedLeaderAtCamp = function()
        check(flushed == 2 and primaryOwns, "only a saved exact delivery may release the primary-owned view")
        releasings = releasings + 1
        return SCSplitScreenProbe.releaseJoinedLeader()
    end
    SCSplitScreenProbe.flushGlobalModDataForWorldExit = function()
        flushed = flushed + 1
        if expireDuringSave then primaryOwns = false end
        return true
    end
    SC.Persistence = {
        isScheduledSavePending = function(job) return job ~= nil and pending == job end,
        requestScheduledSave = function(viewer, completed)
            check(viewer == player and slot1 == reserve, "save is queued before crew release")
            check(command.order == "stay", "old Follow is retired before the camp save")
            pending = { complete = completed }
            saves = saves + 1
            return true, "requested", pending
        end,
        refreshCampReturnCheckpoint = function(document, tripId, slotId)
            if document ~= currentDocument or slotId ~= 2 then return false end
            checkpoint = expedition.export()
            return checkpoint.integration.tripId == tripId
        end,
        save = function() error("camp handoff must not capture the world synchronously") end,
    }
    local function completeSave(x, replaced)
        local job = pending
        pending = nil
        local document = { companions = { delta = { position = { x = x, y = 25, z = 0 } } } }
        currentDocument = not replaced and document or {}
        job.complete(document)
    end
    local full = {}
    for index = 1, 32 do
        full[index] = { version = 1, tripId = "flow-pending-" .. index, requested = 1,
            restock = false, members = {}, items = {} }
    end
    check(expedition.restore({ schema = 2, state = "idle", slotSqlId = 2, deliveries = full }),
        "existing unsettled deliveries occupy every queue slot")
    reserve.x, reserve.y = 25, 25
    player.x, player.y = 46, 24
    function player:getZ() return 1 end
    local records = { { id = "delta", actor = reserve } }
    local plan = {
        kind = "scout", destination = { x = 65, y = 25, z = 0 }, travelMode = "straight",
        doctrine = "stealth", turnHomeAfterHours = 4, restockBaseDuty = true,
        repeatSelection = { group = "alpha", placeId = "65:25:68:28", label = "Police station" },
    }
    local started, reason = expedition.start(records, plan)
    check(not started and reason == "return_delivery_queue_full" and slot1 == nil,
        "a full marked-camp queue refuses departure before taking the view")
    check(expedition.restore({ schema = 2, state = "idle", slotSqlId = 2 }),
        "the same fixture can start with a cleared queue")
    local active
    started, active = expedition.start(records, plan)
    check(started and active.returnCamp and active.repeatPlan and active.scout.returnPoint.x == 25,
        "departing Scout records the marked camp and approved repeat selections")
    local legacy = expedition.export()
    legacy.deliveries = full
    active.suspended = true
    check(expedition.reset() and expedition.restore(legacy),
        "older builds could leave a marked-camp expedition active with a full queue")
    active = expedition.current()
    active.restoring, active.technicalIssue = nil, nil
    active.leader.actor, active.members[reserve] = reserve, true
    active.scout.phase = "awaiting_player"
    local function refused(expected)
        local okay, why = expedition.finishAtPlayer(player, active.returnCamp)
        check(not okay and why == expected and slot1 == reserve and releasings == 0,
            "camp handoff waits with its original view: " .. tostring(why))
    end
    refused("return_camp_primary_map_wait")
    primaryOwns, danger = true, true
    refused("return_camp_unsafe")
    danger = false
    reserve.x = 30
    refused("return_member_not_assembled")
    SC.GameplayUtil.gridSquare = function(x, y, z)
        if x == 25 and y == 25 then return { x = x, y = y, z = z } end
    end
    SC.GameplayUtil.squareOf = function(actor) return actor end
    SC.GameplayUtil.safehouseBlocker = function() return false end
    expedition._stageCampRally(active.returnCamp, scoutClock)
    local stand = expedition.campRallyTargetFor(reserve)
    check(stand and stand.x == 25 and stand.y == 25,
        "the same existing foot-order path gathers an unloaded member at a clear marked square")
    reserve.x = 25
    local settledStand, holding = expedition.campRallyTargetFor(reserve)
    check(settledStand == nil and holding,
        "an arrived member holds at the camp through the final ownership checks")
    refused("return_delivery_queue_full")
    check(saves == 0 and #expedition.export().deliveries == 32,
        "a full delivery queue keeps every exact receipt and the active crew")
    settled["flow-pending-7"] = true
    refused("return_delivery_save_wait")
    refused("return_delivery_save_wait")
    check(saves == 1 and flushed == 0, "in-flight save is reused without flushing or releasing")
    pending = nil
    refused("return_delivery_save_wait")
    check(saves == 2, "a cancelled capture is replaced")
    completeSave(30)
    check(flushed == 0 and slot1 == reserve, "capture outside the camp cannot release the crew")
    refused("return_delivery_save_wait")
    completeSave(25, true)
    check(flushed == 0 and slot1 == reserve, "a superseded document cannot release the crew")
    refused("return_delivery_save_wait")
    expireDuringSave = true
    completeSave(25)
    check(active.returnHandoff == "return_camp_primary_map_wait" and slot1 == reserve,
        "map ownership is still checked after the flush")
    check(checkpoint.integration.tripId == active.radioSession and #checkpoint.deliveries == 31
        and checkpoint.repeatPlan.placeId == "65:25:68:28",
        "the active save holds the new receipt exactly once before UI destruction")
    expireDuringSave, primaryOwns = false, true
    refused("return_delivery_save_wait")
    completeSave(25)
    check(slot1 == nil,
        "the same distant upstairs player can release a safe, primary-owned arrival")
    local idle = expedition.export()
    check(#idle.deliveries == 32 and idle.deliveries[32].tripId == active.radioSession
        and idle.debrief.integration.kind == "scout" and #idle.debrief.integration.items == 0,
        "Scout transfers its restock-only delivery once without evicting work")
    check(expedition.restore(idle) and expedition.lastDebrief().repeatPlan.leaderId == "delta",
        "idle restore preserves the accepted Repeat and the debrief")
    check(expedition.lastDebrief().returnCamp.id == camp.id, "covered arrival preserves the actual camp")
    check(expedition._restoreReturnCamp({ homeBaseId = camp.id }, { returnPoint = camp.core }),
        "a legacy return with the same camp identity and endpoint is recovered")
    check(not expedition._restoreReturnCamp({ homeBaseId = camp.id },
            { returnPoint = { x = 60, y = 60, z = 0 } }),
        "a legacy rendezvous beyond the camp keeps its own destination")

    settled[active.radioSession] = true
    scoutClock = scoutClock + 100
    primaryOwns, releasings = false, 0
    SCSplitScreenProbe.primaryAreaContains = function() return false end
    command.order = "follow"
    started, active = expedition.start({ { id = "delta", actor = reserve } }, {
        kind = "scout", destination = { x = 65, y = 25, z = 0 }, travelMode = "straight", turnHomeAfterHours = 4, doctrine = "stealth",
        repeatSelection = { group = "alpha", placeId = "65:25:68:28", label = "Police station" },
    })
    check(started and active.returnCamp and not active.restockBaseDuty,
        "restock off still captures the same marked camp")
    active.scout.phase = "awaiting_player"
    check(not expedition.finishAtPlayer(player) and slot1 == reserve,
        "the ordinary reunion cannot bypass a marked camp return")
    local remoteAttempts, remoteDrafts = 0, 0
    SC.Persistence.requestRemoteCampSave = function(viewer, callback)
        check(viewer == player and slot1 == reserve and command.order == "stay",
            "remote save staging holds the active view and the accepted camp order")
        remoteDrafts = remoteDrafts + 1
        pending = { complete = callback }
        return true, "requested", pending
    end
    SC.HomeTrip = { remoteAvailable = function() return true end }
    SC.HomeTrip.releaseCampRemote = function(trip, crew, target)
        remoteAttempts = remoteAttempts + 1
        check(trip == active and crew[1] == reserve and target.id == camp.id
                and target.arrival.x1 == area.x1 and target.arrival.z == 0 and command.order == "stay",
            "secondary-only camp passes the exact roster, floor and saved Stay")
        if remoteAttempts == 1 then
            trip.campRelease = { token = 9, slotId = 2, actors = crew }
            local saved = expedition.exportRemoteArrival(trip.integration)
            check(saved.state == "idle" and saved.slotSqlId == 2 and saved.debrief.returnCamp.id == camp.id
                    and saved.debrief.repeatPlan.leaderId == "delta"
                    and saved.deliveries[#saved.deliveries].tripId == trip.radioSession,
                "remote checkpoint holds one final debrief and exact pending delivery")
            return false, "remote_arrival_remove_pending"
        end
        slot1 = nil
        SC.ViewSession.released("expedition", 2)
        return true, 2
    end
    SC.Persistence.remoteArrivalDurable = function(token) return token == 9 end
    refused("return_camp_remote_save_wait")
    refused("return_camp_remote_save_wait")
    check(remoteDrafts == 1 and remoteAttempts == 0,
        "an in-flight remote draft never acquires the native return ticket")
    danger = true
    completeSave(25)
    check(active.returnHandoff == "return_camp_unsafe" and remoteAttempts == 0 and slot1 == reserve,
        "a threat appearing during staging is rechecked before any remote release")
    danger = false
    refused("return_camp_remote_save_wait")
    completeSave(25)
    check(active.returnHandoff == "remote_arrival_remove_pending" and slot1 == reserve and remoteAttempts == 1,
        "temporary post-save failure retains the exact remote transfer")
    check(expedition.pulse() and remoteAttempts == 2 and slot1 == nil,
        "durable teardown completes once before normal expedition movement")
    check(expedition.lastDebrief().returnCamp.id == camp.id
            and not expedition.lastDebrief().integration.restock,
        "remote debrief distinguishes camp arrival from optional restocking")

    scoutClock = scoutClock + 100
    started, active = expedition.start({ { id = "delta", actor = reserve } }, {
        kind = "scout", destination = { x = 65, y = 25, z = 0 }, travelMode = "straight",
    })
    check(started, "distant parking fixture starts an expedition")
    active.scout.phase = "awaiting_player"
    active.scout.vehicle = { state = "home_wait", engineStopped = true }
    reserve.x, active.scout.returnPoint.x = 70, 70
    SC.Driving = { release = function() return true end }
    expedition.pulse()
    check(active.scout.phase == "inbound" and active.scout.returnPoint.x == 25
        and active.scout.vehicle.state == "home_wait",
        "distant marked parking starts a walking return leg toward the camp core")
end)()

SC_TEST_CHECK_SEARCH_PROJECTION = nil
print("EXPEDITION_RESTART_KAHLUA_PASS checks=" .. tostring(checks))
