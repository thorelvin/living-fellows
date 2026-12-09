-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC_TEST_PRIMARY={}
function getSpecificPlayer(index) if index==0 then return SC_TEST_PRIMARY end end

local function event()
    local value = { handlers = {}, failAdd = false, failRemove = false }
    function value.Add(callback)
        if value.failAdd then error("injected lifecycle Add failure") end
        value.handlers[callback] = true
    end
    function value.Remove(callback)
        -- true fails every removal; a function fails only the callbacks it picks,
        -- so one owner can fail while another owner of the same event succeeds.
        local fail = value.failRemove
        if fail == true or (type(fail) == "function" and fail(callback)) then
            error("injected lifecycle Remove failure")
        end
        value.handlers[callback] = nil
    end
    function value.count()
        local count = 0
        for _ in pairs(value.handlers) do count = count + 1 end
        return count
    end
    function value.fire(...)
        for callback in pairs(value.handlers) do callback(...) end
    end
    return value
end

Events = {
    OnInitGlobalModData = event(), OnGameStart = event(), OnSave = event(),
    OnMainMenuEnter = event(),
    LoadGridsquare = event(), OnObjectAdded = event(), OnNewFire = event(),
    OnWeaponHitCharacter = event(), OnZombieDead = event(),
    OnZombieUpdate = event(),
    OnPlayerGetDamage = event(),
    OnPlayerDeath = event(), OnRenderTick = event(),
    OnDeviceText = event(), OnFillWorldObjectContextMenu = event(),
}

SC.Config = { refreshSandbox = function() return true end }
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
SC.Diagnostics = { report = function() end }
SC.Encounter = {
    markPlayerOpened = function() return true end,
    onPlayerContainerOpened = function() return true end,
}
SC.UI = {
    refresh = function() return true end,
    scheduledRefresh = function() return true end,
}
SC.Runtime = {
    starts = 0, resets = 0, failReset = false,
    worldSentinel = { value = "live-world" },
    start = function()
        SC.Runtime.starts = SC.Runtime.starts + 1
        return true, nil, true
    end,
    save = function() return true end,
    reset = function()
        SC.Runtime.resets = SC.Runtime.resets + 1
        if SC.Runtime.failReset then return false, "injected runtime reset failure" end
        SC.Runtime.worldSentinel = nil
        return true
    end,
    onMainMenuEnter = function() return true end,
}

local required = {
    "Call", "StableValue", "Transaction", "NativeList", "Registry", "Vitals", "VitalsTrace",
    "Scheduler", "NativeTraversalActions", "NativeVisualActions", "NativeCombatActions",
    "NativeWorkActions", "NativeMovementActions", "NativeActions", "Performance",
    "ActionSupervisor", "Actor",
    "Persistence", "Vehicle", "Spawn", "GameplayUtil", "Names", "Topology", "PathSearch", "NavTraffic", "NavTraversal",
    "Background", "Dialogue", "Allegiance", "Trade", "FactionLife",
    "TraderCatalog", "TraderSocial", "TraderVisits", "TraderTradeUI", "TraderVehicleGuard",
    "FactionWorld", "FactionBehavior", "OddballRoomGuard", "OddballDistressRadio", "GridRadio", "TaxiBooking", "TaxiCab", "TaxiFares", "TaxiService", "PickupJourney", "PickupRadio", "PickupDispatch", "PickupService", "PickupUI", "Oddballs", "OddballRed", "OddballSpiffo", "OddballWendell", "OddballDeputy",
    "OddballSilas", "OddballRusty", "OddballLonnie", "OddballVirgil", "OddballClem", "OddballPurdy",
    "OddballGale", "OddballButch", "OddballCecil", "OddballAnimals", "OddballHollis", "OddballRoom12",
    "OddballJune", "OddballDefenseLeague", "OddballAshby", "OddballSins", "OddballKris", "OddballEbb",
    "OddballPrentice", "OddballLusk", "OddballVelma", "OddballCorey", "OddballDwight", "OddballRoyce",
    "OddballMose", "OddballAmos", "OddballLester", "OddballVisitors", "OddballTupelo", "OddballAuxiliary",
    "OddballRivals", "OddballBledsoe", "OddballWerewolf", "OddballSkeeter", "OddballMerle", "OddballCrabtree",
    "OddballJedediah", "OddballGideon", "OddballRenfro", "OddballGoatman", "OddballTolliver", "OddballSleeper",
    "OddballElmer", "OddballBigChris", "OddballTommy", "OddballExchange", "OddballGordon", "OddballMorton",
    "OddballMien", "OddballGrinder", "OddballSurvivalist", "OddballVoiceActor", "OddballPyromaniac", "OddballGarageRescue", "OddballDehydrated", "OddballCampStoryteller", "OddballBedridden", "OddballSmoker", "OddballFurryPack", "OddballMilli",
    "ZombieTargeting", "ThreatSet", "PerceptionScan", "Locomotion", "Senses",
    "Navigation", "Positioning", "Combat", "Medical", "Logistics", "Lighting", "Needs", "Downtime",
    "Personality", "PersonalItems", "Relationship", "Objectives", "Journal", "BaseObjectRef", "BaseLife",
    "BaseVisuals", "HygieneEffects", "WorkTransport", "GatherWork",
    "FarmWork", "Fishing", "TrapperWork", "TrapLineWork", "BaseWork", "Production", "InfectionCrisis", "RadioWork", "LifeEvents", "Community", "NicknameLife",
    "DiaryText", "DiaryCatalog", "DiaryItem", "Diary", "Quirks", "Autonomy", "Commands",
    "FactionRecruitment", "Decision", "Support", "ViewControl", "Steering", "UIContext",
    "Net", "Banter", "CombatTrace", "Gestures", "Tales", "WorkRoutes", "ZombieAttack",
}
for _, name in ipairs(required) do SC[name] = SC[name] or {} end
-- SCBootstrap captures this function as its own OnPlayerGetDamage lifecycle
-- callback when it loads, so the stub must exist before SCBootstrap.lua.
SC.Medical.noteNativeDamage = function() return true end
SC.Persistence.bindWorldStore = function() return true end

local function ownedHooks()
    local value = { installed = false, installs = 0, removes = 0,
        failRemove = false }
    function value.installHooks()
        if value.installed then return true end
        value.installed = true
        value.installs = value.installs + 1
        return true
    end
    function value.removeHooks()
        if value.failRemove then return false, "injected contract remove failure" end
        if value.installed then value.removes = value.removes + 1 end
        value.installed = false
        return true
    end
    function value.hooksInstalled() return value.installed end
    return value
end

SC.Factions = ownedHooks()
SC.FactionContracts = ownedHooks()
SC.OddballRoomGuard = { installed = false, installs = 0, removes = 0,
    failRemove = false }
function SC.OddballRoomGuard.install()
    if SC.OddballRoomGuard.installed then return true end
    SC.OddballRoomGuard.installed = true
    SC.OddballRoomGuard.installs = SC.OddballRoomGuard.installs + 1
    return true
end
function SC.OddballRoomGuard.remove()
    if SC.OddballRoomGuard.failRemove then
        return false, "injected room guard remove failure"
    end
    if SC.OddballRoomGuard.installed then
        SC.OddballRoomGuard.removes = SC.OddballRoomGuard.removes + 1
    end
    SC.OddballRoomGuard.installed = false
    return true
end
function SC.OddballRoomGuard.isInstalled()
    return SC.OddballRoomGuard.installed
end
SC.OddballDistressRadio = { installed = false, installs = 0, removes = 0,
    failRemove = false }
function SC.OddballDistressRadio.install()
    if not SC.OddballDistressRadio.installed then
        SC.OddballDistressRadio.installs = SC.OddballDistressRadio.installs + 1
    end
    SC.OddballDistressRadio.installed = true
    return true
end
function SC.OddballDistressRadio.remove()
    if SC.OddballDistressRadio.failRemove then
        return false, "injected distress radio remove failure"
    end
    if SC.OddballDistressRadio.installed then
        SC.OddballDistressRadio.removes = SC.OddballDistressRadio.removes + 1
    end
    SC.OddballDistressRadio.installed = false
    return true
end
function SC.OddballDistressRadio.isInstalled()
    return SC.OddballDistressRadio.installed
end
SC.GridRadio = { installed = false, installs = 0, removes = 0 }
function SC.GridRadio.install()
    if not SC.GridRadio.installed then SC.GridRadio.installs = SC.GridRadio.installs + 1 end
    SC.GridRadio.installed = true
    return true
end
function SC.GridRadio.remove()
    if SC.GridRadio.installed then SC.GridRadio.removes = SC.GridRadio.removes + 1 end
    SC.GridRadio.installed = false
    return true
end
function SC.GridRadio.isInstalled() return SC.GridRadio.installed end
SC.PowerNight={installed=false,installs=0,removes=0}
function SC.PowerNight.install()
    if not SC.PowerNight.installed then SC.PowerNight.installs=SC.PowerNight.installs+1 end
    SC.PowerNight.installed=true return true
end
function SC.PowerNight.remove()
    if SC.PowerNight.installed then SC.PowerNight.removes=SC.PowerNight.removes+1 end
    SC.PowerNight.installed=false return true
end
function SC.PowerNight.isInstalled() return SC.PowerNight.installed end
function SC.PowerNight.reset() end
function SC.PowerNight.restoreKnowledge(actor) SC.PowerNight.restored=actor end
SC.CompanionMap = { installed = false, installs = 0, removes = 0,
    failRemove = false }
function SC.CompanionMap.install()
    if SC.CompanionMap.installed then return true end
    SC.CompanionMap.installed = true
    SC.CompanionMap.installs = SC.CompanionMap.installs + 1
    return true
end
function SC.CompanionMap.remove()
    if SC.CompanionMap.failRemove then
        return false, "injected map remove failure"
    end
    if SC.CompanionMap.installed then SC.CompanionMap.removes = SC.CompanionMap.removes + 1 end
    SC.CompanionMap.installed = false
    return true
end
function SC.CompanionMap.isInstalled() return SC.CompanionMap.installed end

SC.BaseVisuals = { installed = false, installs = 0, removes = 0,
    failRemove = false }
function SC.BaseVisuals.install()
    if SC.BaseVisuals.installed then return true end
    SC.BaseVisuals.installed = true
    SC.BaseVisuals.installs = SC.BaseVisuals.installs + 1
    return true
end
function SC.BaseVisuals.remove()
    if SC.BaseVisuals.failRemove then
        return false, "injected base visuals remove failure"
    end
    if SC.BaseVisuals.installed then SC.BaseVisuals.removes = SC.BaseVisuals.removes + 1 end
    SC.BaseVisuals.installed = false
    return true
end
function SC.BaseVisuals.isInstalled() return SC.BaseVisuals.installed end

-- World noise joins the transactional hook set: the installer hooks whichever
-- of Build 42's loud-event names this install actually publishes, so it has the
-- same install/remove/state contract as the rest.
SC.Senses.installed = false
SC.Senses.installs = 0
SC.Senses.removes = 0
SC.Senses.failRemove = false
function SC.Senses.installWorldNoiseHooks()
    if SC.Senses.installed then return true end
    SC.Senses.installed = true
    SC.Senses.installs = SC.Senses.installs + 1
    return true
end
function SC.Senses.removeWorldNoiseHooks()
    if SC.Senses.failRemove then
        return false, "injected world noise remove failure"
    end
    if SC.Senses.installed then SC.Senses.removes = SC.Senses.removes + 1 end
    SC.Senses.installed = false
    return true
end
function SC.Senses.worldNoiseHooksInstalled() return SC.Senses.installed end

SC.DiaryUI = { installed = false, installs = 0, removes = 0, failRemove = false }
function SC.DiaryUI.install()
    if SC.DiaryUI.installed then return true end
    SC.DiaryUI.installed = true
    SC.DiaryUI.installs = SC.DiaryUI.installs + 1
    return true
end
function SC.DiaryUI.remove()
    if SC.DiaryUI.failRemove then
        return false, "injected diary menu remove failure"
    end
    if SC.DiaryUI.installed then SC.DiaryUI.removes = SC.DiaryUI.removes + 1 end
    SC.DiaryUI.installed = false
    return true
end
function SC.DiaryUI.isInstalled() return SC.DiaryUI.installed end
