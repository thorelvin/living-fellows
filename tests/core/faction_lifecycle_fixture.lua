-- SPDX-License-Identifier: MIT

local SC = LivingFellows

local function event(name)
    local value = { name = name, handlers = {}, failAdd = false }
    function value.Add(callback)
        if value.failAdd then error("injected " .. name .. " Add failure") end
        value.handlers[#value.handlers + 1] = callback
    end
    function value.Remove(callback)
        for index = #value.handlers, 1, -1 do
            if value.handlers[index] == callback then table.remove(value.handlers, index) end
        end
    end
    function value.count()
        return #value.handlers
    end
    function value.fire(...)
        local snapshot = {}
        for index, callback in ipairs(value.handlers) do snapshot[index] = callback end
        for _, callback in ipairs(snapshot) do callback(...) end
    end
    return value
end

Events = {
    OnInitGlobalModData = event("OnInitGlobalModData"),
    OnGameStart = event("OnGameStart"),
    OnSave = event("OnSave"),
    OnMainMenuEnter = event("OnMainMenuEnter"),
    LoadGridsquare = event("LoadGridsquare"),
    OnObjectAdded = event("OnObjectAdded"),
    OnTick = event("OnTick"),
    OnWeaponHitCharacter = event("OnWeaponHitCharacter"),
    OnWeaponSwingHitPoint = event("OnWeaponSwingHitPoint"),
    OnCharacterDeath = event("OnCharacterDeath"),
    OnZombieDead = event("OnZombieDead"),
    OnPlayerGetDamage = event("OnPlayerGetDamage"),
    OnDeviceText = event("OnDeviceText"), OnFillWorldObjectContextMenu = event("OnFillWorldObjectContextMenu"),
}

SC_TEST_PLAYER = {
    notes = {},
    setHaloNote = function(self, message)
        self.notes[#self.notes + 1] = tostring(message)
        return true
    end,
}
function getPlayer() return SC_TEST_PLAYER end
function getSpecificPlayer(index) if index == 0 then return SC_TEST_PLAYER end end

SC_TEST_COUNTS = {
    actorDispose = 0,
    actorReset = 0,
    persistenceRestore = 0,
    schedulerReset = 0,
}

local configValues = {
    factionContractHistoryLimit = 32,
    factionContractMemoryLimit = 64,
    factionContractPromiseLimit = 24,
    factionNotificationLimit = 24,
    factionNotificationFlagLimit = 96,
    productionSpawnCheckIntervalMs = 10000,
    factionPulseIntervalMs = 1000,
    baseAuditIntervalMs = 1000,
    infectionCrisisIntervalMs = 1000,
    communityPulseIntervalMs = 1000,
    persistenceIntervalMs = 10000,
    movementIntervalMs = 100,
    disabledNoticeCooldownMs = 1000,
}

SC.Config = {
    get = function(key) return configValues[key] end,
    refreshSandbox = function() return true end,
    testSet = function(key, value) configValues[key] = value end,
}
local optionDefaults = {
    chatter = "normal", coughSneezes = "normal", ordinaryColds = true,
    protectRecruitedCompanions = false,
}
SC.UserOptions = { loads = 0 }
function SC.UserOptions.get(key) return optionDefaults[key] end
function SC.UserOptions.load()
    SC.UserOptions.loads = SC.UserOptions.loads + 1
    return true
end

SC.Diagnostics = {
    reports = {},
    report = function(subsystem, actorId, message, detail)
        SC.Diagnostics.reports[#SC.Diagnostics.reports + 1] = {
            subsystem = subsystem, actorId = actorId,
            message = message, detail = detail,
        }
    end,
    guard = function(_, _, callback, ...)
        local ok, a, b, c = pcall(callback, ...)
        if not ok then return false, a end
        return true, a, b, c
    end,
    reset = function() SC.Diagnostics.reports = {} end,
}

SC.GameplayUtil = {
    call = function(object, methodName, ...)
        if object == nil or type(object[methodName]) ~= "function" then
            return nil, false, "method unavailable"
        end
        local ok, a, b, c = pcall(object[methodName], object, ...)
        if not ok then return nil, false, tostring(a) end
        return a, true, b, c
    end,
    distance = function() return 0 end,
    nowMs = function() return SC_TEST_CLOCK end,
    squareOccupyingObject = function() return nil end,
    isClearActorSpawnSquare = function(square)
        local utility = SC.GameplayUtil
        return utility.isSafeSpawnSquare(square) == true
            and utility.squareOccupyingObject(square) == nil
    end,
}

SC.Performance = { record = function() return true end }
SC.Transaction = SC.Transaction or {}
SC.Registry = {
    records = function() return {} end,
    byId = function() return nil end,
    idOf = function() return nil end,
    reset = function() return true end,
}
SC.Vitals = { summary = function() return {} end }
SC.VitalsTrace = { reset = function() return true end }
SC.Scheduler = {
    tasks = {},
    reset = function()
        SC_TEST_COUNTS.schedulerReset = SC_TEST_COUNTS.schedulerReset + 1
        SC.Scheduler.tasks = {}
        return true
    end,
    register = function(name, interval, priority, callback, options)
        SC.Scheduler.tasks[name] = {
            interval = interval, priority = priority,
            callback = callback, options = options,
        }
        return true
    end,
    dueFor = function() return false end,
    tick = function() return true end,
}
SC.NativeActions = {}
SC.ActionSupervisor = { reset = function() return true end }
SC.Actor = {
    checkBridge = function() return true, "ready" end,
    disposeAll = function()
        SC_TEST_COUNTS.actorDispose = SC_TEST_COUNTS.actorDispose + 1
        return true
    end,
    reset = function()
        SC_TEST_COUNTS.actorReset = SC_TEST_COUNTS.actorReset + 1
        return true
    end,
    cancelSpawn = function() return true end,
}
SC.Persistence = {
    restore = function()
        SC_TEST_COUNTS.persistenceRestore = SC_TEST_COUNTS.persistenceRestore + 1
        return true
    end,
    save = function() return true end,
    restorePulse = function() return true end,
    reset = function() return true end,
}
SC.Vehicle = {
    reset = function() return true end,
    restorePulse = function() return true end,
    restoreForVehicle = function() return true end,
}
SC.Spawn = {
    reset = function() return true end,
    productionPulse = function() return true end,
    pollPending = function() return nil end,
}

local function resettable()
    return { reset = function() return true end }
end

for _, name in ipairs({
    "Background", "Dialogue", "NativeTraversalActions", "NativeVisualActions",
    "NativeCombatActions", "NativeWorkActions", "NativeMovementActions",
    "Trade", "FactionLife", "FactionWorld",
    "TraderCatalog", "TraderSocial", "TraderVisits", "TraderTradeUI", "TraderVehicleGuard",
    "FactionBehavior", "Oddballs", "OddballDistressRadio", "TaxiBooking", "TaxiCab", "TaxiFares", "TaxiService", "PickupJourney", "PickupRadio", "PickupDispatch", "PickupService", "PickupUI", "OddballRed", "OddballSpiffo", "OddballWendell", "OddballDeputy",
    "OddballSilas", "OddballRusty", "OddballLonnie", "OddballVirgil", "OddballClem", "OddballPurdy",
    "OddballGale", "OddballButch", "OddballCecil", "OddballAnimals", "OddballHollis",
    "OddballRoom12", "OddballJune", "OddballDefenseLeague", "OddballAshby",
    "OddballSins", "OddballKris", "OddballEbb", "OddballPrentice", "OddballLusk",
    "OddballVelma", "OddballCorey", "OddballDwight", "OddballRoyce", "OddballMose",
    "OddballAmos", "OddballLester", "OddballVisitors", "OddballTupelo",
    "OddballAuxiliary", "OddballRivals", "OddballBledsoe", "OddballWerewolf",
    "OddballSkeeter", "OddballMerle", "OddballCrabtree", "OddballJedediah",
    "OddballGideon", "OddballRenfro", "OddballGoatman", "OddballTolliver",
    "OddballSleeper", "OddballElmer", "OddballBigChris", "OddballTommy",
    "OddballExchange", "OddballGordon", "OddballMorton", "OddballMien",
    "OddballGrinder", "OddballSurvivalist", "OddballVoiceActor",
    "OddballPyromaniac", "OddballGarageRescue", "OddballDehydrated", "OddballCampStoryteller", "OddballBedridden", "OddballSmoker", "OddballFurryPack", "OddballMilli",
    "ZombieTargeting", "ThreatSet", "PerceptionScan", "Locomotion", "Senses", "Topology", "PathSearch", "NavTraffic", "NavTraversal", "Allegiance", "Navigation", "Names",
    "Positioning", "Combat", "Medical", "Logistics", "Lighting", "Needs", "Downtime",
    "Personality", "PersonalItems", "Relationship", "Objectives", "Journal",
    "BaseObjectRef", "BaseLife", "HygieneEffects", "WorkTransport", "GatherWork", "FarmWork", "Fishing", "TrapperWork", "TrapLineWork", "BaseWork", "Production",
    "InfectionCrisis", "RadioWork", "LifeEvents", "Community", "NicknameLife",
    "DiaryText", "DiaryCatalog", "DiaryItem", "Diary",
    "Quirks", "Autonomy", "Commands", "FactionRecruitment", "Decision", "Support", "ViewControl", "Steering",
    "UIContext",
    "Net", "Banter", "CombatTrace", "Gestures", "Tales", "WorkRoutes", "ZombieAttack",
}) do
    SC[name] = SC[name] or resettable()
end
SC.TraderVehicleGuard.install = function() return true end
-- SCBootstrap captures this function as its own OnPlayerGetDamage lifecycle
-- callback when it loads, so the stub must exist before SCBootstrap.lua.
SC.Medical.noteNativeDamage = function() return true end
-- World noise is part of the transactional hook set. This harness does not
-- load the real SCSenses, so its stub needs the same install/remove/state
-- contract the bootstrap asks every owner for.
SC.Senses.worldNoiseInstalled = false
function SC.Senses.installWorldNoiseHooks()
    SC.Senses.worldNoiseInstalled = true
    return true
end
function SC.Senses.removeWorldNoiseHooks()
    SC.Senses.worldNoiseInstalled = false
    return true
end
function SC.Senses.worldNoiseHooksInstalled() return SC.Senses.worldNoiseInstalled end
SC.GridRadio = { installed = false }
function SC.GridRadio.install() SC.GridRadio.installed = true return true end
function SC.GridRadio.remove() SC.GridRadio.installed = false return true end
function SC.GridRadio.isInstalled() return SC.GridRadio.installed end

SC.Decision.resetAll = function() return true end
SC.Encounter = {
    markPlayerOpened = function() return true end,
    onPlayerContainerOpened = function() return true end,
}
SC.UI = {
    refresh = function() return true end,
    scheduledRefresh = function() return true end,
    reset = function() return true end,
}

SC.CompanionMap = { installed = false, installs = 0, removes = 0, failInstall = false }
function SC.CompanionMap.install()
    if SC.CompanionMap.installed then return true end
    if SC.CompanionMap.failInstall then return false, "injected map install failure" end
    SC.CompanionMap.installed = true
    SC.CompanionMap.installs = SC.CompanionMap.installs + 1
    return true
end
function SC.CompanionMap.remove()
    if SC.CompanionMap.installed then SC.CompanionMap.removes = SC.CompanionMap.removes + 1 end
    SC.CompanionMap.installed = false
    return true
end
function SC.CompanionMap.isInstalled() return SC.CompanionMap.installed end

SC.BaseVisuals = { installed = false, installs = 0, removes = 0, failInstall = false }
function SC.BaseVisuals.install()
    if SC.BaseVisuals.installed then return true end
    if SC.BaseVisuals.failInstall then return false, "injected base visuals install failure" end
    SC.BaseVisuals.installed = true
    SC.BaseVisuals.installs = SC.BaseVisuals.installs + 1
    return true
end
function SC.BaseVisuals.remove()
    if SC.BaseVisuals.installed then SC.BaseVisuals.removes = SC.BaseVisuals.removes + 1 end
    SC.BaseVisuals.installed = false
    return true
end
function SC.BaseVisuals.isInstalled() return SC.BaseVisuals.installed end

SC.OddballRoomGuard = { installed = false }
function SC.OddballRoomGuard.install()
    SC.OddballRoomGuard.installed = true
    return true
end
function SC.OddballRoomGuard.remove()
    SC.OddballRoomGuard.installed = false
    return true
end
function SC.OddballRoomGuard.isInstalled()
    return SC.OddballRoomGuard.installed
end
SC.OddballDistressRadio = { installed = false }
function SC.OddballDistressRadio.install()
    SC.OddballDistressRadio.installed = true
    return true
end
function SC.OddballDistressRadio.remove()
    SC.OddballDistressRadio.installed = false
    return true
end
function SC.OddballDistressRadio.isInstalled()
    return SC.OddballDistressRadio.installed
end

SC.DiaryUI = { installed = false, installs = 0, removes = 0, failInstall = false }
function SC.DiaryUI.install()
    if SC.DiaryUI.installed then return true end
    if SC.DiaryUI.failInstall then return false, "injected diary menu install failure" end
    SC.DiaryUI.installed = true
    SC.DiaryUI.installs = SC.DiaryUI.installs + 1
    return true
end
function SC.DiaryUI.remove()
    if SC.DiaryUI.installed then SC.DiaryUI.removes = SC.DiaryUI.removes + 1 end
    SC.DiaryUI.installed = false
    return true
end
function SC.DiaryUI.isInstalled() return SC.DiaryUI.installed end

ISInventoryPage = {
    selectContainer = function() return true end,
    setNewContainer = function() return true end,
}

SC.PickupService = SC.PickupService or {}
SC.PickupService.current = SC.PickupService.current or function() return nil end
SC.PickupService.previewCurrent = SC.PickupService.previewCurrent or function() return nil end
