-- SPDX-License-Identifier: MIT

require "SCNamespace"
require "SCLifecycle"
require "SCCustody"
require "SCCustodyWorkChecks"
require "SCCall"
require "SCStableValue"
require "SCSaveSections"
require "SCTransaction"
require "SCNativeList"
require "SCConfig"
require "SCUserOptions"
require "SCNames"
require "SCDiagnostics"
require "SCNet"
require "SCRegistry"
require "SCVitals"
require "SCScheduler"
require "SCNativeTraversalActions"
require "SCNativeVisualActions"
require "SCNativeCombatActions"
require "SCNativeWorkActions"
require "SCNativeMovementActions"
require "SCNativeActions"
require "SCActionSupervisor"
require "SCBackground"
require "SCActor"
require "SCFolkSaves"
require "SCPersistence"
require "SCVehicle"
require "SCSpawn"
require "SCSpawnSafety"
require "SCFirstMeeting"
require "SCGuidance"

require "SCGameplayUtil"
require "SCBanditsAdapter"
require "SCALifeAdapter"
require "SCExternalNpcs"
require "SCPZOptimizerAdapter"
require "SCVitalsTrace"
require "SCBaseObjectRef"
require "SCTopology"
require "SCPathSearch"
require "SCNavTraffic"
require "SCNavTraversal"
require "SCLocomotion"
require "SCDialogue"
require "SCAllegiance"
require "SCFactions"
require "SCTrade"
require "SCCompanionExchange"
require "SCTraderCatalog"
require "SCTraderSocial"
require "SCTraderVisits"
require "SCTraderTradeUI"
require "SCTraderVehicleGuard"
require "SCHouseholdStash"
require "SCFactionRumours"
require "SCFactionCollection"
require "SCFactionExtortion"
require "SCBanditRaidParty"
require "SCBanditRaidLoot"
require "SCBanditRaids"
require "SCFactionLife"
require "SCFactionContracts"
require "SCFactionWorld"
require "SCBanditToll"
require "SCBanditCaptivity"
require "SCHouseholdRefugee"
require "SCBanditEncounter"
require "SCFactionBehavior"
require "SCBanditMenu"
require "SCOddballRoomGuard"
require "SCOddballDistressRadio"
require "SCTaxiBooking"
require "SCTaxiCab"
require "SCTaxiFares"
require "SCTaxiService"
require "SCOddballs"
require "SCOddballCaleb"
require "SCOddballRed"
require "SCOddballSpiffo"
require "SCOddballWendell"
require "SCOddballLoretta"
require "SCOddballMilli"
require "SCOddballWadeBank"
require "SCOddballWade"
require "SCDoorProtection"
require "SCOddballEvacuationShelter"
require "SCOddballEvacuationVehicle"
require "SCOddballEvacuation"
require "SCOddballGale"
require "SCOddballButch"
require "SCOddballCecil"
require "SCOddballAnimals"
require "SCOddballHollis"
require "SCOddballRoom12"
require "SCOddballJune"
require "SCOddballDefenseLeague"
require "SCOddballAshby"
require "SCOddballSins"
require "SCOddballKris"
require "SCOddballEbb"
require "SCOddballPrentice"
require "SCOddballLusk"
require "SCOddballVelma"
require "SCOddballCorey"
require "SCOddballDwight"
require "SCOddballRoyce"
require "SCOddballMose"
require "SCOddballAmos"
require "SCOddballLester"
require "SCOddballVisitors"
require "SCOddballTupelo"
require "SCOddballAuxiliary"
require "SCOddballRivals"
require "SCOddballBledsoe"
require "SCOddballWerewolf"
require "SCOddballSkeeter"
require "SCOddballJogger"
require "SCOddballMerle"
require "SCOddballCrabtree"
require "SCOddballJedediah"
require "SCOddballGideon"
require "SCOddballRenfro"
require "SCOddballGoatman"
require "SCOddballTolliver"
require "SCOddballSleeper"
require "SCOddballElmer"
require "SCOddballBigChris"
require "SCOddballTommy"
require "SCOddballExchange"
require "SCFolkExchange"
require "SCAddonFolk"
require "SCAddonGroups"
require "SCPlaceBuildings"
require "SCPreparedPlaces"
require "SCStoryOutfit"
require "SCScenarios"
require "SCStorySiteSafety"
require "SCStorySites"
require "SCStoryAdmission"
require "SCQuests"
require "SCNotes"
require "SCOddballGordon"
require "SCOddballMorton"
require "SCOddballMien"
require "SCOddballGrinder"
require "SCOddballSurvivalist"
require "SCOddballVoiceActor"
require "SCOddballPyromaniac"
require "SCOddballFenceSite"
require "SCOddballFenceThreats"
require "SCOddballFenced"
require "SCOddballRoadsideAftermath"
require "SCOddballRoadside"
require "SCOddballGarageRescue"
require "SCOddballDehydrated"
require "SCOddballCampStoryteller"
require "SCOddballBedridden"
require "SCOddballSmoker"
require "SCOddballFurryPack"
require "SCOddballDeputy"
require "SCOddballSilas"
require "SCOddballRusty"
require "SCOddballLonnie"
require "SCOddballVirgil"
require "SCOddballClem"
require "SCOddballPurdy"
require "SCCombatTrace"
require "SCZombieTargeting"
require "SCZombieAttack"
require "SCThreatSet"
require "SCCombatThreatModel"
require "SCCombatSquad"
require "SCPerceptionScan"
require "SCSenses"
require "SCWorkRoutes"
require "SCNavRequest"
require "SCNavigation"
require "SCLadderNavigation"
require "SCPositioning"
require "SCCombatActionTypes"
require "SCCombat"
require "SCMedicalProcedures"
require "SCMedicalMedicines"
require "SCMedicalMaintenance"
require "SCMedical"
require "SCMedicalSupplies"
require "SCEncounter"
require "SCLogistics"
require "SCHabits"
require "SCLighting"
require "SCNeeds"
require "SCTVWatching"
require "SCComputerUse"
require "SCRadioListening"
require "SCBandageWash"
require "SCTailoring"
require "SCNativeWorkout"
require "SCDowntimeActivities"
require "SCDowntimeStudy"
require "SCDowntimeRespect"
require "SCDowntime"
require "SCPersonality"
require "SCPersonalItems"
require "SCRelationship"
require "SCObjectives"
require "SCJournal"
if type(require) == "function" then require "SCSupplyCategories" end
require "SCBaseLife"
require "SCLogYard"
require "SCBaseVisuals"
require "SCHygieneEffects"
require "SCWorkTransport"
require "SCGatherWork"
require "SCFarmWork"
require "SCAnimalWork"
require "SCAnimalShearing"
require "SCFishing"
require "SCFishingNets"
require "SCTrapperWork"
require "SCTrapCraftWork"
require "SCCampCraft"
require "SCTrapLineWork"
require "SCTrappingXP"
require "SCForage"
require "SCForagerWork"
require "SCExpeditionPhases"
require "SCExpeditionKinds"
require "SCExpeditionTrapLine"
require "SCForageExpedition"
require "SCChefWork"
require "SCBandageWashing"
require "SCMedicalVisits"
require "SCBaseWork"
require "SCCampFireResponse"
require "SCVehicleUnload"
require "SCBaseFuel"
require "SCVehicleRefuel"
require "SCGeneratorRefuel"
require "SCVehicleUpkeep"
require "SCBaseWatch"
require "SCPickupJourney"
require "SCPickupRadio"
require "SCPickupDispatch"
require "SCPickupService"
require "SCPickupJournal"
require "SCPickupUI"
require "SCProduction"
require "SCLoggingWork"
require "SCFieldWork"
require "SCExpeditionWood"
require "SCExpeditionForests"
require "SCFuelStations"
require "SCExpeditionFuel"
require "SCInfectionCrisis"
require "SCLifeEvents"
require "SCSharedHistory"
require "SCCommunity"
require "SCNicknameLife"
require "SCDiaryText"
require "SCVoiceMemory"
require "SCDiaryCatalog"
require "SCDiaryItem"
require "SCDiary"
require "SCQuirks"
require "SCAutonomy"
require "SCCommands"
require "SCCompanionGifts"
require "SCKeySpotter"
require "SCFactionRecruitment"
require "SCTales"
require "SCIntrusiveLines"
require "SCBanter"
require "SCSceneLines"
require "SCFolkSceneLines"
require "SCScenes"
require "SCRecallLines"
require "SCRecall"
require "SCDeepBackground"
require "SCVoiceLayers"
require "SCFolkIdentity"
require "SCFolkVoiceLines"
require "SCFolkVoiceLinesEarly"
require "SCFolkVoiceLinesGroups"
require "SCFolkVoiceLinesLate"
require "SCFolkFarewells"
require "SCFolkVoice"
require "SCWorkVoiceLines"
require "SCWorkVoice"
require "SCGestures"
require "SCBodyLanguage"
require "SCIdle"
require "SCGaze"
require "SCLoadWarning"
require "SCBroadcastMemory"
require "SCBroadcastStudio"
require "SCBroadcast"
require "SCBroadcastMarla"
require "SCBroadcastMall"
require "SCBroadcastEnding"
require "SCBroadcastStory"
require "SCRescue"
require "SCPatientCare"
require "SCRescueOffers"
require "SCDecision"
require "SCCompanionControl"
require "SCPlaces"
require "SCPlaceClearing"
require "SCPlaceProtection"
require "SCPlacedSites"
require "SCAddonDialogue"
require "SCAddonScenes"
require "SCAddonDialogueUI"
require "SCScenarioUI"
require "SCScenarioSetup"
require "SCAddonDebug"
require "SCAddonDialogueTopics"
require "SCSupport"
require "SCUIAddonList"
require "SCUINotebook"
require "SCUI"
require "SCViewControl"
require "SCSteering"
require "SCInteractions"
require "SCApiPeople13"
require "SCApiRescue"
require "SCApiGroups"
require "SCApiInventory"
require "SCApiCompanionControl"
require "SCApiPlaces"
require "SCApiQuests"
require "SCApiNotes"
require "SCApiDialogue"
require "SCApiPeopleEscort"
require "SCAddonTimedActions"
require "SCApiWork"
require "SCUIContext"
require "SCDiaryUI"
require "SCTerminalLines"
require "SCTerminalKnowledge"
require "SCTerminalConversation"
require "SCTerminalBrain"
require "SCTerminalLore"
require "SCTerminalFiles"
require "SCTerminalPresentation"
require "SCTerminalBusinessData"
require "SCTerminalBrands"
require "SCTerminalArtBounds"
require "SCTerminalSystem"
require "SCTerminalPersona"
require "SCTerminalPersonaSpiffy"
require "SCTerminalPersonaEllis"
require "SCTerminalPersonaDuty"
require "SCTerminalPersonaDiscovery"
require "SCTerminalPersonaUI"
require "SCTerminalLockState"
require "SCTerminalLockWords"
require "SCTerminalLockSearch"
require "SCTerminalLockPhysical"
require "SCTerminalLockCardData"
require "SCTerminalLockCard"
require "SCTerminalLockCardUI"
require "SCTerminalLockWheelData"
require "SCTerminalLockWheel"
require "SCTerminalLockWheelUI"
require "SCTerminalLockEmmaData"
require "SCTerminalLockEmma"
require "SCTerminalLockPhone"
require "SCTerminalLockRadio"
require "SCTerminalLockRival"
require "SCTerminalLockStoryData"
require "SCTerminalLockStory"
require "SCTerminalLockCrack"
require "SCTerminalLockCase"
require "SCTerminalLockCrew"
require "SCTerminalLockStashes"
require "SCTerminalDrawers"
require "SCTerminalPayoff"
require "SCTerminalLockArt"
require "SCTerminalLockUI"
require "SCTerminalLocks"
require "SCTerminalLamp"
require "SCTerminalWorld"
require "SCTerminalActions"
require "SCTerminal"
require "SCControlUtil"
require "SCBuildingControls"
require "SCBuildingScan"
require "SCTerminalHardware"
require "SCTerminalRadio"
require "SCTerminalRadioWorkUI"
require "SCTerminalRadioUI"
require "SCPeopleSetup"
require "SCAddonBody"
require "SCPeople"
require "SCCompanionLife"
require "SCPeopleStrangers"
require "SCAddonEndings"
require "SCPeopleEscort"
require "SCAddonStandoff"
require "SCRadioWork"
require "SCGridControl"
require "SCGridRadio"
require "SCPowerNightCatalog"
require "SCPowerNight"
require "SCPowerNightUI"
require "SCTerminalGridUI"
require "SCTerminalScanUI"
require "SCRadioEndpoints"
require "SCGeneratorServices"
require "SCBuildingSecurity"
require "SCBuildingCircuits"
require "SCTerminalServices"
require "SCCompanionMap"
require "ISUI/ISInventoryPage"
require "SCRuntime"
-- Runtime loads the expedition engine before its inbound-only home facade.
require "SCHomeTrip"
require "SCUIHomeTrip"
require "SCHandover"
require "SCHandoverRescue"
require "SCHandoverUI"
require "SCBugReportUI"

local SC = LivingFellows
SC.Bootstrap = SC.Bootstrap or {}

local bootstrap = SC.Bootstrap
local installed = false
local contractsInstalled = false
local cleanupPending = false
local lifecycleOwned = {}

-- Build 42's Kahlua environment does not consistently publish Lua's global
-- next(). Use portable iteration for lifecycle ownership checks.
local function tableHasEntries(value)
    if type(value) ~= "table" then return false end
    for _ in pairs(value) do return true end
    return false
end

local requiredModules = {
    "Call", "StableValue", "Transaction", "NativeList", "Config", "UserOptions", "Diagnostics",
    "Registry", "Vitals", "VitalsTrace", "Scheduler", "NativeTraversalActions", "NativeVisualActions",
    "NativeCombatActions", "NativeWorkActions", "NativeMovementActions",
    "NativeActions", "Performance",
    "ActionSupervisor", "Actor", "Persistence", "Vehicle", "Spawn", "GameplayUtil", "Names", "Topology",
    "BaseObjectRef", "PathSearch", "NavTraffic", "NavTraversal",
    "TaxiCab", "TaxiFares", "TaxiService",
    "TraderCatalog", "TraderSocial", "TraderVisits", "TraderTradeUI", "TraderVehicleGuard",
    "PickupJourney", "PickupRadio", "PickupDispatch", "PickupService", "PickupUI",
    "Background", "Dialogue", "Allegiance", "Factions", "Trade", "HouseholdStash", "FactionRumours", "FactionCollection", "FactionExtortion", "BanditRaidParty", "BanditRaidLoot", "BanditRaids", "FactionLife", "FactionContracts", "FactionWorld",
    "FactionBehavior", "OddballRoomGuard", "OddballDistressRadio", "GridRadio", "TaxiBooking", "Oddballs", "OddballRed", "OddballSpiffo", "OddballWendell", "OddballGale", "OddballButch", "OddballCecil", "OddballAnimals", "OddballHollis", "OddballRoom12", "OddballJune", "OddballDefenseLeague", "OddballAshby", "OddballSins", "OddballKris", "OddballEbb", "OddballPrentice", "OddballLusk", "OddballVelma", "OddballCorey", "OddballDwight", "OddballRoyce", "OddballMose", "OddballAmos", "OddballLester", "OddballVisitors", "OddballTupelo", "OddballAuxiliary", "OddballRivals", "OddballBledsoe", "OddballWerewolf", "OddballSkeeter", "OddballJogger", "OddballMerle", "OddballCrabtree", "OddballJedediah", "OddballGideon", "OddballGoatman", "OddballTolliver", "OddballSleeper", "OddballElmer", "OddballBigChris", "OddballTommy", "OddballExchange", "OddballGordon", "OddballMorton", "OddballMien", "OddballGrinder", "OddballSurvivalist", "OddballVoiceActor", "OddballPyromaniac", "OddballGarageRescue", "OddballDehydrated", "OddballCampStoryteller", "OddballBedridden", "OddballSmoker", "OddballFurryPack", "OddballMilli",
    "OddballDeputy", "OddballSilas", "OddballRusty", "OddballLonnie",
    "OddballVirgil", "OddballClem", "OddballPurdy",
    "ZombieTargeting", "ThreatSet", "PerceptionScan",
    "Locomotion", "Senses", "Navigation", "Positioning", "CombatActionTypes", "Combat", "Medical", "Encounter",
    "Logistics", "Lighting", "Needs", "DowntimeActivities", "DowntimeStudy", "DowntimeRespect", "Downtime", "Personality", "PersonalItems", "Relationship",
    "Objectives", "Journal", "BaseLife", "BaseVisuals", "HygieneEffects", "WorkTransport", "GatherWork",
    "FarmWork", "Fishing", "TrapperWork", "TrapLineWork", "BaseWork", "Production", "InfectionCrisis", "RadioWork", "People",
    "LifeEvents", "Community", "NicknameLife", "DiaryText", "DiaryCatalog", "DiaryItem", "Diary",
    "Quirks", "Autonomy",
    "Commands", "FactionRecruitment", "Decision", "Support", "UI", "ViewControl", "Steering", "UIContext",
    "CompanionMap", "ExpeditionPhases", "ExpeditionKinds", "ExpeditionTrapLine",
    -- Required'd modules that publish a runtime table and are called by name
    -- elsewhere (SCActor's runtimeReleaseHooks reaches ZombieAttack, decision
    -- and work reach the rest). Without an entry here a partial load fails late,
    -- at the first call, instead of failing bootstrap closed.
    "Net", "Banter", "CombatTrace", "Gestures", "Idle", "Tales", "WorkRoutes",
    "ZombieAttack", "DiaryUI",
}

-- Module presence alone is not a usable startup contract. These are the
-- narrow entry points bootstrap owns directly; fail before acquiring any
-- global event if a partial load or incompatible module replaced one.
local requiredFunctions = {
    { "Medical", "noteNativeDamage" },
    { "Config", "refreshSandbox" },
    { "UserOptions", "get" },
    { "UserOptions", "load" },
    { "Diagnostics", "report" },
    { "Runtime", "start" },
    { "Runtime", "reset" },
    { "Runtime", "save" },
    { "Runtime", "onMainMenuEnter" },
    { "Factions", "installHooks" },
    { "Factions", "removeHooks" },
    { "Factions", "hooksInstalled" },
    { "OddballRoomGuard", "install" },
    { "OddballRoomGuard", "remove" },
    { "OddballRoomGuard", "isInstalled" },
    { "OddballDistressRadio", "install" },
    { "OddballDistressRadio", "remove" },
    { "OddballDistressRadio", "isInstalled" },
    { "GridRadio", "install" },
    { "GridRadio", "remove" },
    { "GridRadio", "isInstalled" },
    { "PowerNight", "install" },
    { "PowerNight", "remove" },
    { "PowerNight", "isInstalled" },
    { "FactionContracts", "installHooks" },
    { "FactionContracts", "removeHooks" },
    { "FactionContracts", "hooksInstalled" },
    { "CompanionMap", "install" },
    { "CompanionMap", "remove" },
    { "CompanionMap", "isInstalled" },
    { "DiaryUI", "install" },
    { "DiaryUI", "remove" },
    { "DiaryUI", "isInstalled" },
    { "BaseVisuals", "install" },
    { "BaseVisuals", "remove" },
    { "BaseVisuals", "isInstalled" },
    { "Encounter", "onPlayerContainerOpened" },
    { "UI", "scheduledRefresh" },
}

local function validateModules()
    for _, name in ipairs(requiredModules) do
        if type(SC[name]) ~= "table" then
            return false, "required module is unavailable: SC" .. name
        end
    end
    for _, contract in ipairs(requiredFunctions) do
        local owner = SC[contract[1]]
        if type(owner) ~= "table" or type(owner[contract[2]]) ~= "function" then
            return false, "required module function is unavailable: SC"
                .. contract[1] .. "." .. contract[2]
        end
    end
    return true
end

local contractDefinitions = {
    { name = "faction combat", owner = function() return SC.Factions end,
        install = "installHooks", remove = "removeHooks", state = "hooksInstalled" },
    { name = "encounter room guard", owner = function() return SC.OddballRoomGuard end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "rescue distress radio", owner = function() return SC.OddballDistressRadio end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "grid radio report", owner = function() return SC.GridRadio end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "power night archive", owner = function() return SC.PowerNight end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "terminal damage feedback", owner = function() return SC.TerminalLamp end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "terminal callback", owner = function() return SC.TerminalLockPhone end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "terminal escrow radio", owner = function() return SC.TerminalLockRadio end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "faction contracts", owner = function() return SC.FactionContracts end,
        install = "installHooks", remove = "removeHooks", state = "hooksInstalled" },
    { name = "companion minimap", owner = function() return SC.CompanionMap end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "base visuals", owner = function() return SC.BaseVisuals end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "patient care", owner = function() return SC.PatientCare end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "camp trapping XP", owner = function() return SC.TrappingXP end,
        install = "install", remove = "remove", state = "isInstalled" },
    { name = "diary context menu", owner = function() return SC.DiaryUI end,
        install = "install", remove = "remove", state = "isInstalled" },
    -- World noise is the game telling us something loud happened. Which events
    -- exist varies by install, so the installer hooks what it finds and reports
    -- the rest as absent rather than failing startup over a missing name.
    { name = "world noise", owner = function() return SC.Senses end,
        install = "installWorldNoiseHooks", remove = "removeWorldNoiseHooks",
        state = "worldNoiseHooksInstalled" },
}

local function contractState(contract)
    local owner = contract.owner()
    local callback = owner and owner[contract.state]
    if type(callback) ~= "function" then return false end
    local called, value = pcall(callback)
    return called and value == true
end

local function allContractsInstalled()
    for _, contract in ipairs(contractDefinitions) do
        if not contractState(contract) then return false end
    end
    return true
end

local function anyContractInstalled()
    for _, contract in ipairs(contractDefinitions) do
        if contractState(contract) then return true end
    end
    return false
end

local function rollbackContracts(acquired)
    local failures = {}
    for index = #acquired, 1, -1 do
        local item = acquired[index]
        local owner = item.owner()
        local callback = owner and owner[item.remove]
        local called, ok, reason
        if type(callback) == "function" then
            called, ok, reason = pcall(callback)
        else
            called, ok, reason = false, false, "remover unavailable"
        end
        if not called or ok == false or contractState(item) then
            failures[#failures + 1] = item.name .. ": "
                .. tostring(not called and ok or reason
                    or "rollback postcondition failed")
        end
    end
    contractsInstalled = allContractsInstalled()
    return #failures == 0, table.concat(failures, "; ")
end

local function installContracts()
    local acquired = {}
    for _, contract in ipairs(contractDefinitions) do
        local owner = contract.owner()
        if not contractState(contract) then
            local callback = owner and owner[contract.install]
            if type(callback) ~= "function" then
                local rolledBack, rollbackReason = rollbackContracts(acquired)
                return false, contract.name .. " installer is unavailable"
                    .. (rolledBack and "" or "; rollback incomplete: "
                        .. tostring(rollbackReason))
            end
            local called, ok, reason = pcall(callback)
            if not called or ok ~= true or not contractState(contract) then
                local rolledBack, rollbackReason = rollbackContracts(acquired)
                return false, contract.name .. " hook failed: "
                    .. tostring(called and reason or ok)
                    .. (rolledBack and "" or "; rollback incomplete: "
                        .. tostring(rollbackReason))
            end
            acquired[#acquired + 1] = contract
        end
    end
    contractsInstalled = allContractsInstalled()
    return contractsInstalled, contractsInstalled and nil
        or "one or more runtime contracts failed their installation postcondition"
end

local function removeContracts()
    local failures = {}
    for index = #contractDefinitions, 1, -1 do
        local contract = contractDefinitions[index]
        local owner = contract.owner()
        local callback = owner and owner[contract.remove]
        if type(callback) == "function" then
            local called, ok, reason = pcall(callback)
            if not called or ok == false or contractState(contract) then
                failures[#failures + 1] = contract.name .. ": "
                    .. tostring(not called and ok or reason or "removal postcondition failed")
            end
        else
            failures[#failures + 1] = contract.name .. ": remover unavailable"
        end
    end
    contractsInstalled = allContractsInstalled()
    return #failures == 0, table.concat(failures, "; ")
end

local function startRuntime()
    if SC.PowerNight then SC.PowerNight.restoreKnowledge(getSpecificPlayer(0)) end
    local _, runtimeReason, operational = SC.Runtime.start()
    if operational == false then
        SC.State.active = false
        SC.State.disabledReason = runtimeReason
        SC.Diagnostics.report("bootstrap", nil, "runtime start failed", runtimeReason)
        return false, runtimeReason
    end
    if SC.TrapLineWork and SC.TrapLineWork.restoreSavedBait then
        local restored, detail = pcall(SC.TrapLineWork.restoreSavedBait)
        if not restored then SC.Diagnostics.report("trapping", nil, "could not restore remote trap bait", detail) end
    end
    if SC.DoorProtection then SC.DoorProtection.reconcileLoaded() end
    return true
end

local function onGameStart()
    -- The native trap system may load after the first bootstrap in some contexts.
    SC.TrappingXP.install()
    SC.PatientCare.install()
    if SC.BugReportUI then
        local attached, reason = pcall(SC.BugReportUI.install, MainScreen and MainScreen.instance)
        if not attached then SC.Diagnostics.report("bug-report", nil, "could not attach pause-menu form", reason) end
    end
    local optionsLoaded, optionsReason = SC.UserOptions.load()
    if not optionsLoaded then
        SC.Diagnostics.report("user_options", nil,
            "could not load ModOptions.ini", optionsReason)
    end
    if SC.Config and type(SC.Config.refreshSandbox) == "function" then
        SC.Config.refreshSandbox()
    end
    local valid, reason = validateModules()
    if not valid then
        SC.State.active = false
        SC.State.disabledReason = reason
        SC.Diagnostics.report("bootstrap", nil, "module contract failed", reason)
        return
    end
    local contractsOk, contractsReason = installContracts()
    if not contractsOk then
        SC.State.active = false
        SC.State.disabledReason = contractsReason
        SC.Diagnostics.report("bootstrap", nil, "runtime contracts failed", contractsReason)
        return
    end
    if SC.GridControl then SC.GridControl.restore() end
    local deferred
    if SC.Handover then
        local called,recovered,recoverReason,waiting=pcall(SC.Handover.reconcile,startRuntime)
        if not called or not recovered then
            local reason=called and recoverReason or recovered
            SC.State.active=false;SC.State.disabledReason=tostring(reason)
            SC.Diagnostics.report("handover",nil,"recovery pending; world records preserved",reason)
            if SC.Handover.current() then
                SC.Handover.install()
                if SC.HandoverUI then SC.HandoverUI.install();SC.HandoverUI.open() end
            end
            return
        end
        deferred=waiting==true
        if deferred then
            SC.State.active=false;SC.State.disabledReason=SC.Handover.error()
        end
    end
    if not deferred then startRuntime() end
    if SC.Handover then SC.Handover.install() end
    if SC.HandoverUI then
        SC.HandoverUI.install()
        if deferred then SC.HandoverUI.open() end
    end
end

local function onSave()
    local ok, reason = SC.Runtime.save()
    if not ok then SC.Diagnostics.report("persistence", nil, "OnSave failed", reason) end
    if SCSplitScreenProbe ~= nil then
        local saved, value = pcall(SCSplitScreenProbe.saveRetainedCorpseChunksNow)
        if not saved or value ~= true then
            SC.Diagnostics.report("persistence", nil,
                "native corpse chunk save failed", tostring(value))
        end
    end
end

local function onInitGlobalModData(isNewGame)
    if SC.ScenarioSetup then SC.Diagnostics.guard("story-setup", nil, SC.ScenarioSetup.bindWorld, isNewGame) end
    if SC.ApiHost then
        if SC.ApiHost.bindCampWork and SC.ApiHost.hasAddons() then
            SC.ApiHost.bindCampWork(SC.CampJobs, SC.BaseLife, SC.WorkSteps)
        end
        if SC.ApiHost.bindDowntime and SC.ApiHost.hasAddons() then
            SC.ApiHost.bindDowntime(SC.Downtime)
        end
        if SC.ApiHost.bindSearch and SC.ApiHost.hasAddons() then
            SC.ApiHost.bindSearch(SC.SupplyCategories.add)
        end
        if SC.ApiHost.bindFolk and SC.ApiHost.hasAddons() then
            SC.ApiHost.bindFolk(SC.AddonFolk.binder(SC.ApiHost.guard, SC.ApiDialogue))
        end
        if SC.ApiHost.bindGroups and SC.ApiHost.hasAddons() then
            SC.ApiHost.bindGroups(SC.AddonGroups.binder(SC.ApiPeople13 and SC.ApiPeople13.spawnRule))
        end
        if SC.ApiRescue and SC.ApiHost.hasAddons() then SC.ApiRescue.bind() end
        SC.ApiHost.seal()
        -- Break continuity if the last add-on with a zone is removed.
        if SC.ApiHost.save and SC.ApiHost.save.bindAreas then SC.ApiHost.save.bindAreas() end
        if SC.PeopleStrangers and SC.ApiHost.peopleOwnerPresent then
            SC.PeopleStrangers.bindOwnerCheck(SC.ApiHost.peopleOwnerPresent)
            SC.People.bindOwnerCheck(SC.ApiHost.peopleOwnerPresent)
            if SC.PeopleEscort then SC.PeopleEscort.bindOwnerCheck(SC.ApiHost.peopleOwnerPresent) end
            if SC.AddonStandoff then SC.AddonStandoff.bindOwnerCheck(SC.ApiHost.peopleOwnerPresent) end
            if SC.PlaceProtection then SC.PlaceProtection.bindOwnerCheck(SC.ApiHost.peopleOwnerPresent) end
            if SC.PlacedSites then SC.PlacedSites.bindOwnerCheck(SC.ApiHost.peopleOwnerPresent) end
            if SC.AddonGroups then SC.AddonGroups.bindOwnerCheck(SC.ApiHost.peopleOwnerPresent) end
        end
        -- Keep the read-only path to a pending return even if the world
        -- lost its last add-on during an interrupted location check.
        if SC.StoryAdmission and SC.ApiHost.events then
            SC.StoryAdmission.bindReady(SC.ApiHost.events.readyPending)
        end
        if SC.Scenarios and SC.ApiHost.save then
            SC.Scenarios.bindHost(SC.ApiHost.save.field("scenario", { depth = 4, entries = 64 }),
                SC.ApiHost.peopleOwnerPresent)
            if SC.BroadcastStory then SC.BroadcastStory.bind() end
        end
        if SC.ApiNotes and SC.ApiHost.save then SC.ApiNotes.bindHost() end
        if SC.ApiHost.save and SC.PreparedPlaces then
            SC.PreparedPlaces.bindHost(SC.ApiHost.save.field("preparedPlaces", SC.PreparedPlaces.limits),
                SC.ApiHost.placeOwnerPresent)
        end
        if SC.ApiHost.save and SC.AddonGroups and SC.AddonGroups.bindManualHost then
            SC.AddonGroups.bindManualHost(SC.ApiHost.save.field("manualGroups", SC.AddonGroups.manualLimits))
        end
        if SC.ApiQuests and SC.ApiHost.save and SC.ApiHost.hasAddons() then
            SC.ApiQuests.bindHost()
        end
        if SC.AddonEndings and SC.ApiHost.save and SC.ApiHost.hasAddons() then
            SC.AddonEndings.bindHost(SC.ApiHost.save.field("endings", SC.AddonEndings.limits))
        end
        -- A route stop's or an escort end's line or conversation.
        if SC.ApiDialogue then
            if SC.CompanionControl then SC.CompanionControl.bindStopTalk(SC.ApiDialogue.atStop) end
            if SC.PeopleEscort then SC.PeopleEscort.bindStopTalk(SC.ApiDialogue.atStop) end
        end
    end
    SC.SupplyCategories.seal()
    if SC.Oddballs and type(SC.Oddballs.seal) == "function" then SC.Oddballs.seal() end
    if SC.CampJobs then SC.CampJobs.seal() end
    if SC.DowntimeActivities then SC.DowntimeActivities.seal() end
    if SC.Decision then SC.Decision.seal() end
    -- Old-world teardown can still report failures after leaving play.
    if SC.Diagnostics and SC.Diagnostics.clearReportLines then SC.Diagnostics.clearReportLines() end
    if SC.PowerNight then SC.PowerNight.reset() end
    if SC.Broadcast then SC.Broadcast.reset() end
    if SC.BroadcastMarla then SC.BroadcastMarla.reset() end
    if SC.BroadcastMall then SC.BroadcastMall.reset() end
    if SC.BroadcastEnding then SC.BroadcastEnding.reset() end
    if SC.TerminalLockPhone then SC.TerminalLockPhone.reset() end
    if SC.TerminalLockRadio then SC.TerminalLockRadio.reset() end
    if SC.TerminalLocks then SC.TerminalLocks.reset() end
    if SC.GridControl then SC.GridControl.reset() end
    if SC.GridRadio then SC.GridRadio.reset() end
    local ok, reason = SC.Persistence.bindWorldStore(isNewGame == true)
    if not ok then
        SC.Diagnostics.report("persistence", nil,
            "OnInitGlobalModData failed", reason)
    end
end

local function installStoryMenu()
    SC.Scenarios.bindPreview(SC.ApiHost.previewScenarios)
    SC.ScenarioSetup.install()
end

local function refreshStoryMenu()
    if SC.ScenarioSetup then SC.Diagnostics.guard("story-setup", nil, installStoryMenu) end
end

local function onMainMenuEnter()
    if SC.PowerNight then SC.PowerNight.reset() end
    if SC.Broadcast then SC.Broadcast.reset() end
    if SC.BroadcastMarla then SC.BroadcastMarla.reset() end
    if SC.BroadcastMall then SC.BroadcastMall.reset() end
    if SC.BroadcastEnding then SC.BroadcastEnding.reset() end
    if SC.LoadWarning then SC.LoadWarning.install() end
    if SC.HandoverUI then SC.HandoverUI.installResume() end
    if SC.HandoverRescue then
        local okay,reason=SC.HandoverRescue.prepareReset()
        if not okay then SC.Diagnostics.report('handover',nil,'view teardown pending',reason) end
    end
    if SC.Handover then SC.Handover.reset() end
    if SC.HandoverRescue then SC.HandoverRescue.reset() end
    if SC.HandoverUI then SC.HandoverUI.close() end
    if SC.TerminalLockPhone then SC.TerminalLockPhone.reset() end
    if SC.TerminalLockRadio then SC.TerminalLockRadio.reset() end
    if SC.TerminalLocks then SC.TerminalLocks.reset() end
    if SC.DoorProtection then SC.DoorProtection.reset() end
    SC.Runtime.onMainMenuEnter()
    refreshStoryMenu()
    if SC.GridControl then SC.GridControl.reset() end
    if SC.GridRadio then SC.GridRadio.reset() end
end

local function onSquareLoaded(square)
    if SC.CampFireResponse then SC.CampFireResponse.observeLoadedSquare(square) end
    if SC.TerminalHardware then
        local ok,reason=pcall(SC.TerminalHardware.observeSquare,square)
        if not ok then SC.Diagnostics.report("terminal-load",nil,"radio restore failed",reason) end
    end
    if SC.DoorProtection then
        local okay, reason = pcall(SC.DoorProtection.onSquareLoaded, square)
        if not okay then
            SC.Diagnostics.report("door-protection", nil, "protected door restore failed", reason)
        end
    end
end
local function onObjectAdded(object)
    if SC.Encounter and type(SC.Encounter.noteScavengeObjectAdded) == "function" then
        pcall(SC.Encounter.noteScavengeObjectAdded, object)
    end
    if SC.TerminalHardware then
        local ok,reason=pcall(SC.TerminalHardware.observeObject,object)
        if not ok then SC.Diagnostics.report("terminal-place",nil,"radio restore failed",reason) end
    end
end
local lifecycleDefinitions = {
    { event = function() return Events and Events.OnPlayerGetDamage end,
        callback = SC.Medical.noteNativeDamage, name = "OnPlayerGetDamage" },
    { event = function() return Events and Events.OnInitGlobalModData end,
        callback = onInitGlobalModData, name = "OnInitGlobalModData" },
    { event = function() return Events and Events.OnGameStart end,
        callback = onGameStart, name = "OnGameStart" },
    { event = function() return Events and Events.OnSave end,
        callback = onSave, name = "OnSave" },
    { event = function() return Events and Events.OnMainMenuEnter end,
        callback = onMainMenuEnter, name = "OnMainMenuEnter" },
    { event = function() return Events and Events.OnResetLua end,
        callback = refreshStoryMenu, name = "OnResetLua", optional = true },
    { event = function() return Events and Events.OnInitWorld end,
        callback = function()
            if SC.ScenarioSetup then SC.ScenarioSetup.initWorld() end
        end, name = "OnInitWorld", optional = true },
    { event = function() return Events and Events.OnKeyPressed end,
        callback = function(key)
            if SC.ScenarioSetup then SC.Diagnostics.guard("story-setup", nil, SC.ScenarioSetup.key, key) end
        end, name = "OnKeyPressed", optional = true },
    { event = function() return Events and Events.LoadGridsquare end,
        callback = onSquareLoaded, name = "LoadGridsquare" },
    { event = function() return Events and Events.OnNewFire end,
        callback = function(fire)
            if SC.CampFireResponse then SC.CampFireResponse.observeFire(fire) end
        end, name = "OnNewFire", optional = true },
    { event = function() return Events and Events.OnObjectAdded end,
        callback = onObjectAdded, name = "OnObjectAdded" },
}

-- A failed install rollback is not an installed bootstrap. Keep the exact
-- callback ownership separately so a later install/remove can finish cleanup
-- without falsely returning success from the ordinary `installed` fast path.
local function cleanupPartialInstall()
    local failures = {}
    for index = #lifecycleDefinitions, 1, -1 do
        local entry = lifecycleDefinitions[index]
        if lifecycleOwned[entry.name] == true then
            local event = entry.event()
            local called, reason = pcall(event.Remove, entry.callback)
            if called then
                lifecycleOwned[entry.name] = nil
            else
                failures[#failures + 1] = entry.name .. ": " .. tostring(reason)
            end
        end
    end
    local contractsRemoved, contractReason = removeContracts()
    if not contractsRemoved then
        failures[#failures + 1] = tostring(contractReason)
    end
    cleanupPending = #failures > 0 or tableHasEntries(lifecycleOwned)
        or anyContractInstalled()
    installed = false
    SC.Modules.bootstrap = nil
    return not cleanupPending, table.concat(failures, "; ")
end

function bootstrap.install()
    if installed then return true end
    if cleanupPending or tableHasEntries(lifecycleOwned) or anyContractInstalled() then
        local cleaned, cleanupReason = cleanupPartialInstall()
        if not cleaned then
            return false, "prior partial bootstrap install could not be cleaned: "
                .. tostring(cleanupReason)
        end
    end
    local valid, reason = validateModules()
    if not valid then return false, reason end
    local available = {}
    for _, entry in ipairs(lifecycleDefinitions) do
        local event = entry.event()
        if event and type(event.Add) == "function" and type(event.Remove) == "function" then
            available[#available + 1] = entry
        elseif not entry.optional then
            return false, "required Project Zomboid lifecycle events are unavailable: " .. entry.name
        end
    end
    local contractsOk, contractsReason = installContracts()
    if not contractsOk then
        local cleaned, cleanupReason = cleanupPartialInstall()
        if not cleaned then
            contractsReason = tostring(contractsReason) .. "; cleanup incomplete: "
                .. tostring(cleanupReason)
        end
        return false, contractsReason
    end
    local added = {}
    for _, entry in ipairs(available) do
        local event = entry.event()
        local ok, addReason = pcall(event.Add, entry.callback)
        if not ok then
            local rollbackFailures = {}
            for index = #added, 1, -1 do
                local prior = added[index]
                local priorEvent = prior.event()
                local removed, removeReason = pcall(priorEvent.Remove, prior.callback)
                if removed then
                    lifecycleOwned[prior.name] = nil
                else
                    rollbackFailures[#rollbackFailures + 1] = prior.name .. ": "
                        .. tostring(removeReason)
                end
            end
            local contractsRemoved, contractRemoveReason = removeContracts()
            if not contractsRemoved then
                rollbackFailures[#rollbackFailures + 1] = tostring(contractRemoveReason)
            end
            if #rollbackFailures > 0 then
                cleanupPending = true
                installed = false
                SC.Modules.bootstrap = nil
                return false, entry.name .. " hook failed: " .. tostring(addReason)
                    .. "; rollback incomplete: " .. table.concat(rollbackFailures, "; ")
            end
            cleanupPending = false
            return false, entry.name .. " hook failed: " .. tostring(addReason)
        end
        added[#added + 1] = entry
        lifecycleOwned[entry.name] = true
    end
    installed = true
    cleanupPending = false
    SC.Modules.bootstrap = true
    return true
end

function bootstrap.remove()
    if not installed then
        if cleanupPending or tableHasEntries(lifecycleOwned) or anyContractInstalled() then
            return cleanupPartialInstall()
        end
        return true
    end
    local removed = {}
    local function restoreRemovedLifecycle()
        local failures = {}
        for index = #removed, 1, -1 do
            local entry = removed[index]
            local event = entry.event()
            local called, reason = pcall(event.Add, entry.callback)
            if called then
                lifecycleOwned[entry.name] = true
            else
                failures[#failures + 1] = entry.name .. ": " .. tostring(reason)
            end
        end
        return #failures == 0, table.concat(failures, "; ")
    end

    for index = #lifecycleDefinitions, 1, -1 do
        local entry = lifecycleDefinitions[index]
        -- Install skips an optional event the game does not provide, so there
        -- is no hook of ours to remove from it.
        if not entry.optional or lifecycleOwned[entry.name] == true then
            local event = entry.event()
            local called, reason = pcall(event.Remove, entry.callback)
            if not called then
                local restored, restoreReason = restoreRemovedLifecycle()
                return false, entry.name .. " removal failed: " .. tostring(reason)
                    .. (restored and "" or "; lifecycle rollback failed: "
                        .. tostring(restoreReason))
            end
            removed[#removed + 1] = entry
            lifecycleOwned[entry.name] = nil
        end
    end

    local contractsOk, contractsReason = removeContracts()
    if not contractsOk then
        contractsInstalled = false
        local restoredContracts, restoreContractsReason = installContracts()
        local restoredLifecycle, restoreLifecycleReason = restoreRemovedLifecycle()
        local detail = tostring(contractsReason)
        if not restoredContracts then
            detail = detail .. "; contract rollback failed: "
                .. tostring(restoreContractsReason)
        end
        if not restoredLifecycle then
            detail = detail .. "; lifecycle rollback failed: "
                .. tostring(restoreLifecycleReason)
        end
        return false, detail
    end

    -- Runtime teardown is the final commit boundary. No callback ownership is
    -- published as released until native/Lua world state has also reset. A
    -- failed reset restores every long-lived hook so cleanup can be retried.
    local resetCalled, resetOk, resetReason = pcall(SC.Runtime.reset, true)
    if not resetCalled or resetOk ~= true then
        contractsInstalled = false
        local restoredContracts, restoreContractsReason = installContracts()
        local restoredLifecycle, restoreLifecycleReason = restoreRemovedLifecycle()
        local detail = "runtime reset failed; bootstrap ownership restored: "
            .. tostring(resetCalled and resetReason or resetOk)
        if not restoredContracts then
            detail = detail .. "; contract rollback failed: "
                .. tostring(restoreContractsReason)
        end
        if not restoredLifecycle then
            detail = detail .. "; lifecycle rollback failed: "
                .. tostring(restoreLifecycleReason)
        end
        return false, detail
    end
    installed = false
    cleanupPending = false
    lifecycleOwned = {}
    if SC.ScenarioSetup then SC.Diagnostics.guard("story-setup", nil, SC.ScenarioSetup.reset) end
    SC.Modules.bootstrap = nil
    return true, ""
end

function bootstrap.isInstalled()
    return installed and not cleanupPending
end

function bootstrap.cleanupPending()
    return cleanupPending
end

local ok, reason = bootstrap.install()
if not ok then
    SC.State.disabledReason = reason
    SC.Diagnostics.report("bootstrap", nil, "bootstrap installation failed", reason)
end

return bootstrap
