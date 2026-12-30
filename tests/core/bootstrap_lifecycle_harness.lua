-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local SC = LivingFellows
check(SC.Bootstrap.isInstalled() and Events.OnInitGlobalModData.count() == 1
        and Events.OnGameStart.count() == 1
        and Events.OnSave.count() == 1 and Events.OnMainMenuEnter.count() == 1,
    "bootstrap atomically owns one copy of each lifecycle hook: "
        .. tostring(SC.State.disabledReason))
check(Events.LoadGridsquare.count()==1 and Events.OnObjectAdded.count()==1,
    "mounted radio load/place hooks are owned by the bootstrap transaction")
do
    local savedDiagnostics, savedRescue = SC.Diagnostics, SC.HandoverRescue
    local savedBind, savedRadioReset = SC.Persistence.bindWorldStore, SC.GridRadio.reset
    local savedOddballs = SC.Oddballs
    local folkBound, folkSealed, folkBoundAtSeal = false, false, false
    local savedBinder, folkConversations = SC.AddonFolk.binder, nil
    SC.AddonFolk.binder = function(guard, conversations)
        folkConversations = conversations
        return savedBinder(guard, conversations)
    end
    local savedGroupsBinder, groupsBinders = SC.AddonGroups.binder, 0
    SC.AddonGroups.binder = function(spawnRule)
        groupsBinders = groupsBinders + 1
        return savedGroupsBinder(spawnRule)
    end
    local savedScenariosBind, answerStore, storyOwner = SC.Scenarios.bindHost, nil, nil
    SC.Scenarios.bindHost = function(store, present)
        answerStore, storyOwner = store, present
        return savedScenariosBind(store, present)
    end
    SC.Oddballs = { seal = function()
        folkBoundAtSeal, folkSealed = folkBound, true
    end }
    local lines = {}
    SC.Diagnostics = {
        clearReportLines = function() lines = {} end,
        report = function(_, _, message) lines[#lines + 1] = message end,
    }
    SC.HandoverRescue = {prepareReset = function() return false, "old loader" end, reset = function() end}
    SC.GridRadio.reset = function() end
    check(SC.API.addon({
        id = "test.bootstrap", name = "Bootstrap fixture", version = "1.0", api = "1.0",
    }), "the fixture registers its owner before bootstrap")
    SC.ApiHost.bindAtSeal("supply-test", function(record)
        if record.id ~= "test.bootstrap" then return true end
        folkBound = true
        return SC.SupplyCategories.add({
            id = "test.bootstrap:search", label = "Search fixture", items = { "Base.Garlic" },
        })
    end)
    local decision = { tier = "ROUTINE", run = function() return true, "fixture" end }
    local decisionBound = false
    SC.ApiHost.bindAtSeal("decision-test", function(record)
        if record.id ~= "test.bootstrap" then return true end
        local added, reason = SC.Decision.define("test.bootstrap:behavior", decision)
        decisionBound = added == true
        return added, reason
    end)
    SC.Persistence.bindWorldStore = function()
        check(decisionBound, "the API can bind a decision before its registry seals")
        local decisionAdded, reason = SC.Decision.define("test.bootstrap:late", decision)
        check(decisionAdded == false and reason == "decision_registry_sealed",
            "the decision registry seals before persistence binds")
        check(folkSealed, "Folk definition registration seals before persistence binds")
        check(folkBoundAtSeal, "the API binders finish before Folk definitions seal")
        check(SC.SupplyCategories.byId("test.bootstrap:search") ~= nil,
            "the API binder registers Search supplies before the category registry seals")
        local added, blocked = SC.SupplyCategories.add({
            id = "test.bootstrap:late", label = "Late fixture", items = { "Base.Garlic" },
        })
        check(added == false and blocked == "api_sealed"
                and SC.SupplyCategories.byId("test.bootstrap:late") == nil,
            "Search supply registration seals before persistence binds")
        local handle, reason = SC.API.addon({
            id = "late.bootstrap", name = "Late bootstrap", version = "1.0", api = "1.0",
        })
        check(handle == nil and reason == "api_sealed", "the API seals before persistence binds")
        return false, "new world bind"
    end
    Events.OnMainMenuEnter.fire()
    check(lines[#lines] == "view teardown pending", "exiting world can report a teardown failure")
    Events.OnInitGlobalModData.fire(false)
    check(#lines == 1 and lines[1] == "OnInitGlobalModData failed",
        "next world's report clears old teardown and retains its own startup failure")
    check(SC.ApiDialogue ~= nil and folkConversations == SC.ApiDialogue,
        "Folk menu choices are given the API's conversation side")
    check(groupsBinders == 1, "add-on households are bound at the seal: " .. groupsBinders)
    check(answerStore and type(answerStore.read) == "function" and type(answerStore.write) == "function"
        and storyOwner == SC.ApiHost.peopleOwnerPresent, "story starts are given the save slot for the answer")
    SC.Scenarios.bindHost = savedScenariosBind
    SC.AddonFolk.binder = savedBinder
    SC.AddonGroups.binder = savedGroupsBinder
    SC.Diagnostics, SC.HandoverRescue = savedDiagnostics, savedRescue
    SC.Persistence.bindWorldStore, SC.GridRadio.reset = savedBind, savedRadioReset
    SC.Oddballs = savedOddballs
end
-- OnPlayerGetDamage has two owners: the terminal lamp contract and the
-- bootstrap's own native damage note.
check(SC.TerminalLamp.isInstalled() and Events.OnPlayerGetDamage.count()==2
        and SC.TerminalLamp.install() and Events.OnPlayerGetDamage.count()==2,
    "terminal damage feedback is owned once through its production installer")
check(type(SC.Medical.noteNativeDamage)=="function"
        and Events.OnPlayerGetDamage.handlers[SC.Medical.noteNativeDamage]==true,
    "native damage notes are owned once by the bootstrap lifecycle")
check(SC.TerminalLockPhone.isInstalled() and SC.TerminalLockRadio.isInstalled()
        and Events.OnDeviceText.count()==1 and Events.OnFillWorldObjectContextMenu.count()==1
        and SC.TerminalLockPhone.install() and SC.TerminalLockRadio.install()
        and Events.OnDeviceText.count()==1 and Events.OnFillWorldObjectContextMenu.count()==1,
    "callback and escrow listeners are installed once through bootstrap")
do
    local previous, priorFire = SC.TerminalHardware, SC.CampFireResponse
    local loaded, placed, fireDiscovered, fireSquare
    SC.TerminalHardware = { observeSquare = function(value) loaded = value end,
        observeObject = function(value) placed = value end }
    SC.CampFireResponse = { observeFire = function(value) fireDiscovered = value end,
        observeLoadedSquare = function(value) fireSquare = value end }
    local square, object, fire = {}, {}, {}
    Events.LoadGridsquare.fire(square)
    Events.OnObjectAdded.fire(object)
    Events.OnNewFire.fire(fire)
    check(loaded == square and placed == object, "world load/place events dispatch their exact native radio candidates")
    check(fireSquare == square and fireDiscovered == fire and Events.OnNewFire.count() == 1,
        "the bootstrap owns one native fire observation hook and dispatches exact fire and square hints")
    SC.TerminalHardware, SC.CampFireResponse = previous, priorFire
end
check(SC.Factions.installs == 1 and SC.FactionContracts.installs == 1
        and SC.OddballRoomGuard.installs == 1
        and SC.OddballDistressRadio.installs == 1
        and SC.CompanionMap.installs == 1 and SC.BaseVisuals.installs == 1
        and SC.DiaryUI.installs == 1,
    "bootstrap owns the faction, encounter guard, minimap, base-visual, and diary hooks")
-- The diary context menu used to install itself at module load, outside the
-- install transaction: a failed bootstrap could not roll it back and a teardown
-- left the global event handler behind.
check(SC.DiaryUI.isInstalled(),
    "the diary context menu is owned by the bootstrap transaction, not self-installed")
check(SC.GridRadio.installs == 1,
    "the grid radio report hook is owned by the bootstrap transaction, not self-installed")

local nativeCareStart = function() end
ISApplyBandage, ISSplint = { start = nativeCareStart }, { start = nativeCareStart }
local nativeTrapRemoval = function() return true end
STrapGlobalObject = { removeAnimal = nativeTrapRemoval }
local previousTrapLine, baitRestoreOrder = SC.TrapLineWork, {}
SC.TrapLineWork = { restoreSavedBait = function()
    baitRestoreOrder[#baitRestoreOrder + 1] = SC.Runtime.starts
end }
Events.OnGameStart.fire()
local observeDressing, observeSplint = ISApplyBandage.start, ISSplint.start
local trapRemovalHook = STrapGlobalObject.removeAnimal
Events.OnGameStart.fire()
SC.TrapLineWork = previousTrapLine
check(#baitRestoreOrder == 2 and baitRestoreOrder[1] == 1 and baitRestoreOrder[2] == 2,
    "managed bait is restored after each world runtime has loaded its camp")
check(SC.PatientCare.isInstalled() and observeDressing ~= nativeCareStart and observeSplint ~= nativeCareStart
        and observeDressing == ISApplyBandage.start and observeSplint == ISSplint.start,
    "bootstrap observes both late treatment actions exactly once")
check(SC.TrappingXP.isInstalled() and trapRemovalHook ~= nativeTrapRemoval
        and STrapGlobalObject.removeAnimal == trapRemovalHook,
    "bootstrap loads a late native trap hook once on world start")
check(SC.PowerNight.restored==SC_TEST_PRIMARY,
    "world start restores the current player's durable recorded lessons")
check(SC.UserOptions.loads == 2 and SC.Runtime.starts == 2
        and SC.Factions.installs == 1
        and SC.FactionContracts.installs == 1
        and SC.OddballRoomGuard.installs == 1
        and SC.OddballDistressRadio.installs == 1
        and SC.CompanionMap.installs == 1
        and SC.BaseVisuals.installs == 1 and SC.DiaryUI.installs == 1,
    "world starts do not duplicate long-lived hooks")

local removed, removeReason = SC.Bootstrap.remove()
check(removed and removeReason == "" and Events.OnInitGlobalModData.count() == 0
        and Events.OnGameStart.count() == 0
        and Events.OnSave.count() == 0 and Events.OnMainMenuEnter.count() == 0
        and not SC.Factions.installed and not SC.FactionContracts.installed
        and not SC.OddballRoomGuard.installed
        and not SC.OddballDistressRadio.installed
        and not SC.CompanionMap.installed and not SC.BaseVisuals.installed
        and not SC.DiaryUI.installed and not SC.GridRadio.installed,
    "bootstrap removal releases every lifecycle and contract hook")
check(Events.LoadGridsquare.count()==0 and Events.OnObjectAdded.count()==0 and Events.OnNewFire.count()==0,
    "radio load/place callbacks are removed with the bootstrap")
check(not SC.TerminalLockPhone.isInstalled() and not SC.TerminalLockRadio.isInstalled()
        and Events.OnDeviceText.count()==0 and Events.OnFillWorldObjectContextMenu.count()==0,
    "teardown releases callback and escrow listeners")
check(not SC.TerminalLamp.isInstalled() and Events.OnPlayerGetDamage.count()==0,
    "terminal damage feedback is removed with the bootstrap")
check(not SC.PatientCare.isInstalled() and ISApplyBandage.start == nativeCareStart and ISSplint.start == nativeCareStart,
    "bootstrap teardown restores treatment starts")
check(not SC.TrappingXP.isInstalled() and STrapGlobalObject.removeAnimal == nativeTrapRemoval,
    "bootstrap teardown restores the original trap handler")

do
    -- A game without the optional native fire event installs without it, and
    -- teardown must not try to remove a hook that was never added.
    local fireEvent = Events.OnNewFire
    Events.OnNewFire = nil
    local withoutFire, withoutFireReason = SC.Bootstrap.install()
    check(withoutFire == true and Events.OnGameStart.count() == 1 and Events.LoadGridsquare.count() == 1,
        "bootstrap installs when the optional fire event is missing: " .. tostring(withoutFireReason))
    local released, releasedReason = SC.Bootstrap.remove()
    check(released == true and releasedReason == "" and not SC.Bootstrap.isInstalled()
            and Events.OnGameStart.count() == 0 and Events.LoadGridsquare.count() == 0
            and Events.OnSave.count() == 0 and not SC.Factions.installed,
        "bootstrap teardown skips the missing optional fire event and releases every other hook: "
            .. tostring(releasedReason))
    Events.OnNewFire = fireEvent
end

local optionLoad = SC.UserOptions.load
SC.UserOptions.load = nil
local optionsInstalled, optionsReason = SC.Bootstrap.install()
check(not optionsInstalled
        and string.find(tostring(optionsReason), "SCUserOptions.load", 1, true)
        and Events.OnGameStart.count() == 0 and not SC.Factions.installed,
    "bootstrap rejects an incomplete user options contract before acquiring hooks")
SC.UserOptions.load = optionLoad

local damageNote = SC.Medical.noteNativeDamage
SC.Medical.noteNativeDamage = nil
local damageInstalled, damageReason = SC.Bootstrap.install()
check(not damageInstalled and tostring(damageReason):find("SCMedical.noteNativeDamage",1,true)
        and Events.OnPlayerGetDamage.count()==0 and Events.OnGameStart.count()==0,
    "a missing native-damage callback rejects bootstrap before any hooks are acquired")
SC.Medical.noteNativeDamage = damageNote

Events.OnSave.failAdd = true
local installed, reason = SC.Bootstrap.install()
check(not installed and string.find(tostring(reason), "OnSave hook failed", 1, true)
        and not SC.Bootstrap.isInstalled() and Events.OnGameStart.count() == 0
        and Events.OnSave.count() == 0 and not SC.Factions.installed
        and not SC.FactionContracts.installed and not SC.CompanionMap.installed
        and not SC.OddballRoomGuard.installed
        and not SC.OddballDistressRadio.installed
        and not SC.BaseVisuals.installed and not SC.DiaryUI.installed
        and not SC.PatientCare.isInstalled() and ISApplyBandage.start == nativeCareStart and ISSplint.start == nativeCareStart
        and not SC.TrappingXP.isInstalled() and STrapGlobalObject.removeAnimal == nativeTrapRemoval,
    "partial lifecycle installation rolls back every acquired hook")

Events.OnSave.failAdd = false
check(SC.Bootstrap.install() and SC.Bootstrap.remove(),
    "bootstrap can install cleanly after a rolled-back failure")

-- A rollback failure must never reuse the fully-installed fast path. The
-- partial faction hook remains explicitly cleanup-pending until its remover
-- succeeds, and repeated install calls stay failed without adding callbacks.
Events.OnSave.failAdd = true
SC.Factions.failRemove = true
installed, reason = SC.Bootstrap.install()
check(not installed and SC.Bootstrap.cleanupPending()
        and not SC.Bootstrap.isInstalled() and SC.Factions.installed
        and Events.OnGameStart.count() == 0 and Events.OnSave.count() == 0,
    "failed install rollback is observable without claiming full installation")
local repeated, repeatedReason = SC.Bootstrap.install()
check(not repeated and string.find(tostring(repeatedReason),
        "prior partial bootstrap install", 1, true) ~= nil
        and not SC.Bootstrap.isInstalled() and Events.OnGameStart.count() == 0,
    "repeated install cannot bypass unresolved partial-hook cleanup")
SC.Factions.failRemove = false
Events.OnSave.failAdd = false
check(SC.Bootstrap.install() and SC.Bootstrap.isInstalled()
        and not SC.Bootstrap.cleanupPending() and SC.Bootstrap.remove(),
    "bootstrap cleans a prior partial install before acquiring a complete set")

local function allOwned()
    return SC.Bootstrap.isInstalled()
        and Events.OnInitGlobalModData.count() == 1
        and Events.OnGameStart.count() == 1 and Events.OnSave.count() == 1
        and Events.OnMainMenuEnter.count() == 1
        and Events.LoadGridsquare.count()==1 and Events.OnObjectAdded.count()==1
        and SC.TerminalLamp.isInstalled() and Events.OnPlayerGetDamage.count()==2
        and Events.OnPlayerGetDamage.handlers[SC.Medical.noteNativeDamage]==true
        and SC.Factions.installed and SC.FactionContracts.installed
        and SC.OddballRoomGuard.installed
        and SC.OddballDistressRadio.installed
        and SC.CompanionMap.installed and SC.BaseVisuals.installed
        and SC.DiaryUI.installed
end

check(SC.Bootstrap.install(), "bootstrap installs for removal failure matrix")
SC.Runtime.worldSentinel = { value = "runtime-reset-boundary" }
local liveSentinel = SC.Runtime.worldSentinel
SC.Runtime.failReset = true
removed, removeReason = SC.Bootstrap.remove()
check(not removed and string.find(tostring(removeReason), "runtime reset failed", 1, true)
        and allOwned() and SC.Runtime.worldSentinel == liveSentinel,
    "failed runtime reset retains every bootstrap-owned callback and contract")
SC.Runtime.failReset = false
check(SC.Bootstrap.remove(), "bootstrap removal retries after runtime reset failure")

check(SC.Bootstrap.install(), "terminal damage callback removal fixture installs")
-- Fail only the lamp's callback. The bootstrap's native damage note on the same
-- event is removed first and must come back with the rollback.
Events.OnPlayerGetDamage.failRemove=function(callback)
    return callback~=SC.Medical.noteNativeDamage
end
removed,removeReason=SC.Bootstrap.remove()
check(not removed and allOwned()
        and string.find(tostring(removeReason),"terminal damage feedback",1,true),
    "a failed terminal damage callback removal retains its ownership and rolls back")
Events.OnPlayerGetDamage.failRemove=false
check(SC.Bootstrap.remove() and Events.OnPlayerGetDamage.count()==0,
    "terminal damage callback removal can be retried without orphaned events")

for _, entry in ipairs({
    { name = "OnMainMenuEnter", event = Events.OnMainMenuEnter },
    { name = "OnSave", event = Events.OnSave },
    { name = "OnGameStart", event = Events.OnGameStart },
    { name = "OnInitGlobalModData", event = Events.OnInitGlobalModData },
    { name = "LoadGridsquare", event = Events.LoadGridsquare },
    { name = "OnObjectAdded", event = Events.OnObjectAdded },
    { name = "OnPlayerGetDamage", event = Events.OnPlayerGetDamage },
}) do
    check(SC.Bootstrap.install(), entry.name .. " removal fixture installs")
    SC.Runtime.worldSentinel = { value = entry.name }
    local sentinel = SC.Runtime.worldSentinel
    local resetsBeforeFailure = SC.Runtime.resets
    entry.event.failRemove = true
    removed, removeReason = SC.Bootstrap.remove()
    check(not removed
            and string.find(tostring(removeReason), entry.name, 1, true) ~= nil
            and allOwned() and SC.Runtime.resets == resetsBeforeFailure
            and SC.Runtime.worldSentinel == sentinel,
        entry.name .. " removal failure rolls lifecycle ownership back exactly")
    entry.event.failRemove = false
    check(SC.Bootstrap.remove(), entry.name .. " removal retry releases all ownership")
end

for _, entry in ipairs({
    { name = "faction combat", owner = SC.Factions },
    { name = "encounter room guard", owner = SC.OddballRoomGuard },
    { name = "rescue distress radio", owner = SC.OddballDistressRadio },
    { name = "faction contracts", owner = SC.FactionContracts },
    { name = "companion minimap", owner = SC.CompanionMap },
    { name = "base visuals", owner = SC.BaseVisuals },
    { name = "diary context menu", owner = SC.DiaryUI },
}) do
    check(SC.Bootstrap.install(), entry.name .. " removal fixture installs")
    SC.Runtime.worldSentinel = { value = entry.name }
    local sentinel = SC.Runtime.worldSentinel
    local resetsBeforeFailure = SC.Runtime.resets
    entry.owner.failRemove = true
    removed, removeReason = SC.Bootstrap.remove()
    check(not removed
            and string.find(tostring(removeReason), entry.name, 1, true) ~= nil
            and allOwned() and SC.Runtime.resets == resetsBeforeFailure
            and SC.Runtime.worldSentinel == sentinel,
        entry.name .. " removal failure restores lifecycle and contract ownership")
    entry.owner.failRemove = false
    check(SC.Bootstrap.remove(), entry.name .. " removal retry releases all ownership")
end

do
    local H=SC.Handover
    local token='lf-handover-recovery-000000000001'
    local receipt={phase='committing',kind='companion',id='Mara',token=token,snapshot='durable Mara snapshot'}
    local store={schema=1,pending=receipt,retired={Mara=token},crew={}}
    SC_TEST_GLOBAL_MOD_DATA[H.KEY]=store
    local stale=SC_TEST_PRIMARY
    local successor={md={LF_HandoverToken=token}}
    local queued,ack,startedWith
    local recoveryAttempts,queuedSaves=0,0
    local speed=1
    function setGameSpeed(value) speed=value end
    SC.GameplayUtil.modData=function(actor) return actor.md end
    SC.GameplayUtil.isDead=function() return false end
    SC.GameplayUtil.call=function() end
    SC.HandoverUI={install=function() end,open=function() end,close=function() end}
    SCBridge={
        prepareHandoverPlayer=function(snapshot,savedToken)
            assert(snapshot==receipt.snapshot and savedToken==token,'recovery uses the exact durable snapshot')
            return successor
        end,
        recoverHandoverPlayer=function(actor,savedToken)
            recoveryAttempts=recoveryAttempts+1
            assert(actor==successor and savedToken==token and store.pending==receipt,'native recovery uses the original receipt')
            if recoveryAttempts==1 then error('injected native startup recovery failure') end
            queued=actor
            return true
        end,
        pollHandoverPlayerAdmission=function()
            if queued then SC_TEST_PRIMARY=queued;queued=nil end
            return SC_TEST_PRIMARY
        end,
        requestHandoverPlayerSave=function()
            assert(SC_TEST_PRIMARY==successor and successor.md.LF_HandoverReady==token..'-ready',
                'only the admitted successor receives the save marker')
            queuedSaves=queuedSaves+1
            return true
        end,
        handoverPlayerSaved=function(marker) return ack==marker end,
    }
    SCSplitScreenProbe={flushGlobalModDataForWorldExit=function() return true end}
    SC.Persistence.save=function()
        assert(startedWith==successor and speed==0,'finish saves the restored runtime while still paused')
        return true
    end
    local startRuntime=SC.Runtime.start
    SC.Runtime.start=function()
        assert(speed==0 and H.retired('Mara'),'runtime restores while paused and excludes the saved source')
        startedWith=SC_TEST_PRIMARY
        return startRuntime()
    end
    local starts=SC.Runtime.starts
    check(SC.Bootstrap.install(),'bootstrap installs for startup Handover recovery')
    Events.OnGameStart.fire()
    Events.OnRenderTick.fire()
    check(H.current().phase=='recovering' and speed==0 and recoveryAttempts==1
            and SC_TEST_PRIMARY==stale and SC.Runtime.starts==starts and Events.OnRenderTick.count()==1,
        'a native startup exception retains the journal and delays ordinary startup')
    SC_TEST_CLOCK=SC_TEST_CLOCK+999
    Events.OnRenderTick.fire()
    check(recoveryAttempts==1 and store.pending==receipt,'startup recovery backs off with the receipt intact')
    SC_TEST_CLOCK=SC_TEST_CLOCK+1
    Events.OnRenderTick.fire()
    check(recoveryAttempts==2 and H.current().phase=='admitting' and queued==successor
            and SC.Runtime.starts==starts,
        'the render callback retries the original native admission before starting the runtime')
    Events.OnRenderTick.fire()
    check(H.current().phase=='saving' and SC_TEST_PRIMARY==successor and startedWith==successor
            and SC.PowerNight.restored==successor and SC.Runtime.starts==starts+1 and queuedSaves==1 and speed==0,
        'bootstrap starts the ordinary runtime with the admitted successor while play is paused')
    ack=token..'-ready'
    SC_TEST_CLOCK=SC_TEST_CLOCK+250
    Events.OnRenderTick.fire()
    check(H.current()==nil and not store.pending and store.retired.Mara==token and store.last.token==token
            and not queued and SC_TEST_PRIMARY==successor and SC.Runtime.starts==starts+1
            and queuedSaves==1 and recoveryAttempts==2 and speed==1,
        'durable acknowledgement completes the same journal exactly once and resumes play')
    store.pending={phase='complete',kind='companion',id='Mara',token=token}
    Events.OnGameStart.fire()
    check(H.current().phase=='saving' and SC.Runtime.starts==starts+2 and recoveryAttempts==2 and speed==0,
        'a successor already loaded from disk keeps ordinary startup ordering')
    Events.OnRenderTick.fire()
    check(H.current()==nil and not store.pending and queuedSaves==1 and speed==1,
        'an already acknowledged successor can finish without queuing another save')
    H.reset()
    check(SC.Bootstrap.remove(),'bootstrap releases its test callbacks after recovery')
end

print("BOOTSTRAP_LIFECYCLE_KAHLUA_PASS checks=" .. tostring(checks))
