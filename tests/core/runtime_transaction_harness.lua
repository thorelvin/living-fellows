-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local SC = LivingFellows
local fixture = SC_RUNTIME_FIXTURE
local readyEvents = {}
SC.Lifecycle.on("game.ready", "event-runtime-fixture", function(event)
    local saved = SC.Runtime.save()
    readyEvents[#readyEvents + 1] = { payload = event, tick = SC.Runtime.isTickAttached(),
        tasks = SC.Runtime.tasksRegistered(), canSave = saved }
end)
local prior = {
    schema = 999,
    companions = { alpha = { id = "alpha", sentinel = "must-survive" } },
    nested = { one = { two = "exact" } },
}
fixture.setDocument(prior)

local function assertBlockedStart(label, configure, restoreConfigure)
    if configure then configure() end
    if restoreConfigure then restoreConfigure() end
    local saveCalls = SC.Persistence.saveCalls
    local resets = SC.Persistence.resetCalls
    local ready, reason, operational = SC.Runtime.start()
    check(ready == false and operational == false and reason ~= nil,
        label .. " is a fatal, checked startup failure")
    local saved, saveReason = SC.Runtime.save()
    check(saved == false
            and string.find(tostring(saveReason), "blocked", 1, true) ~= nil
            and SC.Persistence.saveCalls == saveCalls,
        label .. " keeps OnSave fail-closed before restore commit")
    check(fixture.document() == prior
            and fixture.document().companions.alpha.sentinel == "must-survive"
            and SC.Persistence.resetCalls == resets,
        label .. " preserves the exact nonempty prior save document")
end

fixture.bridgeThrows = true
assertBlockedStart("bridge exception")
fixture.bridgeThrows = false

fixture.rejectTask = "vitals"
assertBlockedStart("scheduler rejection")
fixture.rejectTask = nil

local inventoryPage = ISInventoryPage
ISInventoryPage = nil
assertBlockedStart("container-hook installation failure")
ISInventoryPage = inventoryPage

fixture.failTickAdd = true
assertBlockedStart("tick attachment failure")
fixture.failTickAdd = false
check(fixture.tickCount() == 0 and not SC.Runtime.isTickAttached()
        and not SC.Runtime.tasksRegistered(),
    "failed startup phases leave no partial tick or scheduler ownership")

fixture.restoreResult = false
fixture.restoreReason = "unsupported schema fixture"
local restoreCalls = SC.Persistence.restoreCalls
assertBlockedStart("restore rejection")
check(SC.Persistence.restoreCalls == restoreCalls + 1,
    "restore rejection was reached only after infrastructure preflight")
assertBlockedStart("repeated restore rejection")
check(SC.Persistence.restoreCalls == restoreCalls + 2 and fixture.document() == prior,
    "repeated startup cannot clear the blocked persistence document")
check(#readyEvents == 0, "a failed startup must never publish readiness")

fixture.restoreResult = true
fixture.restoreReason = nil
local ready, reason, operational = SC.Runtime.start()
check(ready == false and operational == true
        and reason == "fixture has no actor provider",
    "provider unavailability remains operational after restore commits")
check(SC.Runtime.isTickAttached() and SC.Runtime.tasksRegistered()
        and fixture.tickCount() == 1,
    "successful startup publishes exactly one tick and task set")
local readyEvent = readyEvents[1]
local fields = 0
if readyEvent then
    for _ in pairs(readyEvent.payload) do fields = fields + 1 end
end
check(#readyEvents == 1 and readyEvent and readyEvent.tick and readyEvent.tasks
        and readyEvent.canSave and fields == 0 and getmetatable(readyEvent.payload) == nil,
    "the first restore and Runtime commit precede exactly one empty ready notification")
local restoredOnFirstStart = SC.Persistence.restoreCalls
local late = 0
SC.Lifecycle.on("game.ready", "event-late-listener", function() late = late + 1 end)
SC.Runtime.start()
check(#readyEvents == 1 and late == 0 and SC.Persistence.restoreCalls == restoredOnFirstStart,
    "duplicate GameStart never replays readiness, including to a new listener")

local disposals = SC.Actor.disposeCalls
local registryResets = SC.Registry.resetCalls
local persistenceResets = SC.Persistence.resetCalls
fixture.failTickRemove = true
local reset, resetReason = SC.Runtime.reset(true)
check(reset == false
        and SC.Actor.disposeCalls == disposals
        and SC.Registry.resetCalls == registryResets
        and SC.Persistence.resetCalls == persistenceResets,
    "tick-removal failure stops teardown before native and Lua ownership changes")
check(SC.Runtime.isTickAttached() and fixture.tickCount() == 1,
    "failed tick teardown retains the live callback for a checked retry")
fixture.failTickRemove = false

fixture.prepareResult = false
fixture.prepareReason = "injected pending-ticket refusal"
reset, resetReason = SC.Runtime.reset(true)
check(reset == false
        and string.find(tostring(resetReason), "pending-ticket refusal", 1, true) ~= nil
        and SC.Actor.disposeCalls == disposals
        and SC.Registry.resetCalls == registryResets
        and SC.Persistence.resetCalls == persistenceResets,
    "persistence cancellation refusal retains actor, registry, and persistence references")
check(SC.Runtime.isTickAttached() and fixture.tickCount() == 1,
    "persistence preflight failure transactionally restores runtime infrastructure")

fixture.prepareResult = true
fixture.prepareReason = nil
check(SC.Runtime.reset(true) == true
        and SC.Actor.disposeCalls == disposals + 1
        and SC.Registry.resetCalls == registryResets + 1
        and SC.Persistence.resetCalls == persistenceResets + 1,
    "teardown retry commits only after every preflight succeeds")

-- A gameplay subsystem may reject reset while it still owns an action token.
-- Continue resetting independent gameplay peers, but preserve the actor,
-- registry, and diagnostics ledgers and report a checked retryable failure.
ready, reason, operational = SC.Runtime.start()
check(operational == true, "runtime restarts for subsystem-reset rejection fixture")
check(#readyEvents == 2 and late == 1 and readyEvents[2].payload ~= readyEvent.payload,
    "a subsequent load publishes a fresh ready event once again")
local factionResets = SC.Factions.resetCalls
local communityResets = SC.Community.resetCalls
local actorResets = SC.Actor.resetCalls
registryResets = SC.Registry.resetCalls
local diagnosticResets = SC.Diagnostics.resetCalls
local diagnosticReports = SC.Diagnostics.reportCalls
SC.Decision.resetMode = "false"
reset, resetReason = SC.Runtime.reset(true)
check(reset == false
        and string.find(tostring(resetReason), "decision reset rejection", 1, true) ~= nil
        and SC.Factions.resetCalls == factionResets + 1
        and SC.Community.resetCalls == communityResets + 1,
    "false subsystem reset is reported after best-effort peer cleanup")
check(SC.Actor.resetCalls == actorResets
        and SC.Registry.resetCalls == registryResets
        and SC.Diagnostics.resetCalls == diagnosticResets
        and SC.Diagnostics.reportCalls > diagnosticReports,
    "subsystem rejection preserves ownership and diagnostic evidence")
SC.Decision.resetMode = "success"
check(SC.Runtime.reset(true) == true,
    "subsystem-reset rejection remains retryable")

ready, reason, operational = SC.Runtime.start()
check(operational == true, "runtime restarts for subsystem-reset exception fixture")
actorResets = SC.Actor.resetCalls
registryResets = SC.Registry.resetCalls
diagnosticResets = SC.Diagnostics.resetCalls
SC.Decision.resetMode = "throw"
local menuReset, menuReason = SC.Runtime.onMainMenuEnter()
check(menuReset == false
        and tostring(menuReason) ~= ""
        and string.find(tostring(menuReason),
            "runtime subsystem reset was incomplete", 1, true) ~= nil
        and string.find(tostring(menuReason), "decision:", 1, true) ~= nil
        and SC.Actor.resetCalls == actorResets
        and SC.Registry.resetCalls == registryResets
        and SC.Diagnostics.resetCalls == diagnosticResets,
    "main-menu teardown propagates a subsystem reset exception without erasing evidence")
SC.Decision.resetMode = "success"
check(SC.Runtime.reset(true) == true,
    "exceptional subsystem teardown remains retryable")

do
    -- Another mod may wrap the item-transfer action after Living Fellows did.
    -- UIBridge then leaves its own wrapper in that chain as a pass-through, so
    -- the hook can never hold a main-menu teardown back.
    ready, reason, operational = SC.Runtime.start()
    check(operational == true, "runtime restarts for the foreign transfer wrapper fixture")
    local savedBridge = SC.UIBridge
    local removals = 0
    SC.UIBridge = {
        transferHookState = function() return true, false end,
        removeTransferHook = function()
            removals = removals + 1
            return true, "transfer hook left inert"
        end,
        installTransferHook = function() return true end,
    }
    reset, resetReason = SC.Runtime.reset(true)
    SC.UIBridge = savedBridge
    check(reset == true and removals == 1,
        "a transfer hook wrapped by another mod does not block teardown: "
            .. tostring(resetReason))
end

do
    -- Card readers install only the inventory context event in an empty
    -- roster. A refused teardown must restore it without activating the
    -- unrelated transfer wrappers that have never been installed.
    ready, reason, operational = SC.Runtime.start()
    check(operational == true, "runtime restarts for menu-only inventory rollback")
    local savedBridge = SC.UIBridge
    local installed, menuAllowed = true, true
    local removals, menuInstalls, transferInstalls = 0, 0, 0
    SC.UIBridge = {
        transferHookState = function() return false, true end,
        inventoryMenuInstalled = function() return installed end,
        removeTransferHook = function() removals=removals+1;installed=false;return true end,
        installTransferHook = function() transferInstalls=transferInstalls+1;return true end,
        installInventoryMenu = function()
            menuInstalls=menuInstalls+1
            if not menuAllowed then return false,"injected inventory menu restore refusal" end
            installed=true return true
        end,
    }
    local actorDisposals, registryClears, persistenceClears = SC.Actor.disposeCalls,
        SC.Registry.resetCalls, SC.Persistence.resetCalls
    local document, saves = fixture.document(), SC.Persistence.saveCalls
    fixture.prepareResult=false fixture.prepareReason="injected menu-only preflight refusal"
    reset, resetReason = SC.Runtime.reset(true)
    check(not reset and string.find(tostring(resetReason),"menu-only preflight refusal",1,true)
        and installed and menuInstalls==1 and transferInstalls==0 and removals==1,
        "failed persistence preflight restores menu-only inventory hook without installing transfer wrappers")
    check(SC.Runtime.isTickAttached() and fixture.tickCount()==1
        and SC.Actor.disposeCalls==actorDisposals and SC.Registry.resetCalls==registryClears
        and SC.Persistence.resetCalls==persistenceClears and SC.Persistence.saveCalls==saves
        and fixture.document()==document,
        "menu-only rollback preserves the exact live runtime and persistence ownership")
    fixture.prepareResult=true fixture.prepareReason=nil
    check(SC.Runtime.reset(true) and not installed and removals==2 and menuInstalls==1 and transferInstalls==0,
        "successful teardown retry removes the restored menu without installing transfer wrappers")

    ready, reason, operational = SC.Runtime.start()
    check(operational == true, "runtime restarts for refused menu-only restoration")
    installed=true menuAllowed=false
    actorDisposals, registryClears, persistenceClears = SC.Actor.disposeCalls,
        SC.Registry.resetCalls, SC.Persistence.resetCalls
    document, saves = fixture.document(), SC.Persistence.saveCalls
    fixture.prepareResult=false fixture.prepareReason="injected menu-only preflight refusal"
    SC.State.active=true
    reset, resetReason = SC.Runtime.reset(true)
    check(not reset and string.find(tostring(resetReason),"inventory menu restore refusal",1,true)
        and string.find(tostring(resetReason),"infrastructure rollback failed",1,true)
        and not installed and transferInstalls==0,
        "refused menu restoration reports the failed infrastructure rollback without activating transfer wrappers")
    check(not SC.State.active and SC.State.disabledReason==resetReason
        and SC.Runtime.save()==false and SC.Persistence.saveCalls==saves and fixture.document()==document
        and SC.Actor.disposeCalls==actorDisposals and SC.Registry.resetCalls==registryClears
        and SC.Persistence.resetCalls==persistenceClears,
        "failed menu-only rollback blocks saves while preserving actor and persistence references")
    fixture.prepareResult=true fixture.prepareReason=nil menuAllowed=true
    check(SC.Runtime.reset(true),"failed menu-only restoration remains retryable")
    SC.UIBridge=savedBridge
end

do
    -- A transient native-health dip must be tolerated for a bounded window so a
    -- teleport-recovered companion is not despawned before its native state settles
    -- (playtest: "teleported to me, then a health-check despawned her, body never
    -- came back"). Only a persistent failure past the grace window removes the actor.
    local decide = SC.Runtime._healthGateDecisionForTests
    check(type(decide) == "function", "runtime exposes the health-gate decision seam")
    local runtimeState = {}
    check(decide(runtimeState, 1000, 1500) == "defer"
            and runtimeState.healthFailingSince == 1000,
        "first native-health failure is deferred, not an immediate removal")
    check(decide(runtimeState, 2000, 1500) == "defer"
            and runtimeState.healthFailingSince == 1000,
        "a native-health failure within the grace window keeps deferring")
    check(decide(runtimeState, 2600, 1500) == "remove"
            and runtimeState.healthFailingSince == nil,
        "a native-health failure that persists past the grace window removes the actor")
    local recovering = { healthFailingSince = 500 }
    recovering.healthFailingSince = nil
    check(decide(recovering, 3000, 1500) == "defer"
            and recovering.healthFailingSince == 3000,
        "a cleared failure marker restarts the tolerance window on the next dip")

    local placementFailure = SC.Runtime._isRecoverablePlacementFailureForTests
    check(type(placementFailure) == "function",
        "runtime exposes the recoverable world-placement classification seam")
    check(placementFailure("living native companion has no current world square")
            and placementFailure(
                "living native companion is absent from its square moving-object list"),
        "both missing-square and missing moving-list membership are recoverable placement failures")
    check(not placementFailure("native companion occupied a local-player slot"),
        "a non-placement native contract failure still uses the ordinary health gate")

    local postedNearby = SC.Runtime._postedRecoveryNearbyForTests
    local posted = { runtime = { lastStablePosition = { x = 100, y = 200, z = 0 } } }
    check(postedNearby(posted, 105, 206) == true
            and postedNearby(posted, 131, 200) == false
            and postedNearby({ runtime = {} }, 100, 200) == false,
        "a follower rests in place only when the player is near its verified position")
    posted.runtime.lastStablePosition = nil
    posted.runtime.lastStableSnapshot = { position = { x = 100, y = 200, z = 0 } }
    check(postedNearby(posted, 100, 200) == true,
        "an earlier verified snapshot can anchor posted recovery")

    local oldGameplayUtil = SC.GameplayUtil
    SC.GameplayUtil = SC.GameplayUtil or {}
    local oldPosition = SC.GameplayUtil.position
    local oldLoadedSquare = SC.Persistence.loadedRecoverySquare
    local bedroomSquare = {}
    SC.GameplayUtil.position = function() return 105, 206, 0 end
    SC.Persistence.loadedRecoverySquare = function() return bedroomSquare end
    local chosen, placement = SC.Runtime._followerRecoverySquareForTests(posted, {})
    check(chosen == bedroomSquare and placement == "last_verified_position",
        "a follower missing its square beside the player recovers in its own room")
    SC.Persistence.loadedRecoverySquare = function() return nil end
    chosen, placement = SC.Runtime._followerRecoverySquareForTests(posted, {})
    check(chosen == nil and placement == "deferred_nearby",
        "an unavailable nearby bedroom waits instead of teleporting to the player")
    SC.GameplayUtil.position = oldPosition
    SC.GameplayUtil = oldGameplayUtil
    SC.Persistence.loadedRecoverySquare = oldLoadedSquare

    local repairSchedule = SC.Runtime._repairNativeScheduleForTests
    local ghost = { scheduled = false, repairs = 0 }
    function ghost:isScheduled() return self.scheduled end
    function ghost:ensureScheduled()
        self.repairs = self.repairs + 1
        self.scheduled = true
        return true
    end
    local record = { id = "old-base-companion", actor = ghost, runtime = {} }
    local repaired, status = repairSchedule(record, 1000)
    check(repaired == true and status == "repaired"
            and ghost.scheduled == true and ghost.repairs == 1,
        "a mapped but unticked companion rejoins the native update scheduler")
    repaired, status = repairSchedule(record, 2000)
    check(repaired == true and status == "scheduled" and ghost.repairs == 1,
        "a healthy scheduled companion is not registered twice")
    local wasSeated = SC.Vehicle.isNativeSeated
    SC.Vehicle.isNativeSeated = function() return true end
    ghost.scheduled = false
    repaired, status = repairSchedule(record, 3000)
    SC.Vehicle.isNativeSeated = wasSeated
    check(repaired == true and status == "seated" and ghost.repairs == 1,
        "a vehicle passenger is not inserted into an on-foot update slot")
end

do
    ready, reason, operational = SC.Runtime.start()
    check(operational == true and SC.Runtime.isTickAttached(),
        "runtime restarts before the failed driving-release rollback fixture")
    local savedDriving, releaseAllowed = SC.Driving, false
    SC.Driving = { reset = function()
        return releaseAllowed, releaseAllowed and nil or "injected park refusal"
    end }
    local actorDisposals, registryClears, persistenceClears = SC.Actor.disposeCalls,
        SC.Registry.resetCalls, SC.Persistence.resetCalls
    local saves, document = SC.Persistence.saveCalls, fixture.document()
    SC.State.active = true
    fixture.failTickAdd = true
    reset, resetReason = SC.Runtime.reset(true)
    fixture.failTickAdd = false
    check(reset == false and string.find(tostring(resetReason), "park refusal", 1, true)
        and string.find(tostring(resetReason), "infrastructure rollback failed", 1, true),
        "driving release failure reports a failed tick rollback")
    check(not SC.State.active and SC.State.disabledReason == resetReason
        and not SC.Runtime.isTickAttached() and fixture.tickCount() == 0,
        "failed driving rollback disables a runtime whose tick could not be restored")
    check(SC.Runtime.save() == false and SC.Persistence.saveCalls == saves and fixture.document() == document,
        "failed driving rollback blocks saves and preserves the prior document")
    check(SC.Actor.disposeCalls == actorDisposals and SC.Registry.resetCalls == registryClears
        and SC.Persistence.resetCalls == persistenceClears,
        "failed driving rollback retains native actor and Lua cleanup references")
    releaseAllowed = true
    check(SC.Runtime.reset(true), "disabled driving teardown can be retried after parking succeeds")
    SC.Driving = savedDriving
end

do
    local previous, terminalResets = SC.Terminal, 0
    SC.Terminal = { reset = function()
        terminalResets = terminalResets + 1
        return true
    end }
    check(SC.Runtime.reset(true), "world teardown accepts computer terminal cleanup")
    check(terminalResets == 1, "world teardown closes the terminal and releases conversation caches once")
    SC.Terminal = previous
end

do
    -- A saved letter can outlive its add-on. Inspect must work on an empty
    -- roster before the player opens any companion inventory or terminal.
    local previousCheck, previousNotes, previousBridge = SC.Actor.checkBridge, SC.Notes, SC.UIBridge
    local menuInstalls, transferInstalls, menuAtReady = 0, 0, false
    SC.Actor.checkBridge = function() return true end
    SC.Notes = {
        start = function() end,
        hasDefinitions = function() return false end,
    }
    SC.UIBridge = {
        installInventoryMenu = function() menuInstalls = menuInstalls + 1 return true end,
        installTransferHook = function() transferInstalls = transferInstalls + 1 return true end,
    }
    SC.Lifecycle.on("game.ready", "saved-letter-menu", function()
        menuAtReady = menuInstalls == 1
    end)
    ready, reason, operational = SC.Runtime.start()
    SC.Lifecycle.off("game.ready", "saved-letter-menu")
    SC.Actor.checkBridge, SC.Notes, SC.UIBridge = previousCheck, previousNotes, previousBridge
    check(ready and operational and menuAtReady and transferInstalls == 0,
        "saved letters get Inspect before game.ready without definitions or transfer wrappers")
    check(SC.Runtime.reset(true), "runtime resets after the saved letter fixture")
end

do
    -- The vanilla world save carries on regardless, so a computer part that
    -- cannot be recorded yet must not cost the companions their save.
    ready, reason, operational = SC.Runtime.start()
    check(operational == true, "runtime restarts before the computer-part save fixture")
    local previous, saves = SC.TerminalHardware, SC.Persistence.saveCalls
    SC.TerminalHardware = { save = function() return false, "radio channel pending" end }
    SC.Runtime.save()
    check(SC.Persistence.saveCalls == saves + 1,
        "companions still save when a mounted computer part cannot be recorded yet")
    SC.TerminalHardware = previous
end

SC_TEST_REPORT = "RUNTIME_TRANSACTION_KAHLUA_PASS checks=" .. tostring(checks)
print(SC_TEST_REPORT)
