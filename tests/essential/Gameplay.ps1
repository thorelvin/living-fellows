# SPDX-License-Identifier: MIT
. (Join-Path $PSScriptRoot 'GameLoadOrder.ps1')
. (Join-Path $PSScriptRoot 'NativeStarterGoldens.ps1')
. (Join-Path $PSScriptRoot 'PeopleBaselines.ps1')
# Real providers for arbitration fixtures that substitute individual feature APIs.
function Get-ScDecisionOfferFiles {
    (Join-Path $Client 'SCPositioning.lua')
    (Join-Path $Shared 'SCLifecycle.lua')
    (Join-Path $Shared 'SCSaveSections.lua')
    (Join-Path $Client 'SCInfectionCrisis.lua')
    (Join-Path $Client 'SCNeeds.lua')
    (Join-Path $Client 'SCExpeditionIntegration.lua')
    (Join-Path $Client 'SCFieldWork.lua')
    (Join-Path $Client 'SCBaseAlert.lua')
    (Join-Path $Shared 'SCCampJobs.lua')
    (Join-Path $Shared 'SCNativeList.lua')
    (Join-Path $Gameplay 'base_work_fixture.lua')
    (Join-Path $Client 'SCBaseWork.lua')
    (Join-Path $Shared 'SCForceEntryState.lua')
    (Join-Path $Client 'SCForceEntry.lua')
}

# Existing gameplay load order, shared by the essential checks and subject runs.
function Get-ScGameplayFiles {
    @((Join-Path $Core 'core_fixture.lua'))
    (Join-Path $Shared 'SCNamespace.lua')
    (Join-Path $Shared 'SCCampJobs.lua')
    (Join-Path $Shared 'SCCustody.lua')
    (Join-Path $Shared 'SCCustodyWorkChecks.lua')
    (Join-Path $Shared 'SCLifecycle.lua')
    (Join-Path $Shared 'SCSaveSections.lua')
    (Join-Path $Shared 'SCForceEntryState.lua')
    (Join-Path $Shared 'SCSpeechColors.lua')
    (Join-Path $Shared 'SCCall.lua')
    (Join-Path $Shared 'SCStableValue.lua')
    (Join-Path $Shared 'SCTransaction.lua')
    (Join-Path $Shared 'SCNativeList.lua')
    (Join-Path $Shared 'SCConfig.lua')
    (Join-Path $Shared 'SCVitals.lua')
    (Join-Path $Client 'SCGameplayUtil.lua')
    (Join-Path $Essential 'gameplay_fixture.lua')
    @(
        'SCBanditsAdapter.lua',
        'SCStayWithMeAdapter.lua',
        'SCExternalNpcs.lua',
        'SCNames.lua',
        'SCInventoryIndex.lua',
        'SCVitalsTrace.lua',
        'SCBaseObjectRef.lua',
        'SCTopology.lua',
        'SCPathSearch.lua',
        'SCNavTraffic.lua',
        'SCNavTraversal.lua',
        'SCActionSupervisor.lua',
        'SCVehicle.lua',
        'SCLocomotion.lua',
        'SCPerformance.lua',
        'SCDialogue.lua',
        'SCAllegiance.lua',
        'SCLifeEvents.lua',
        'SCSharedHistory.lua',
        'SCCommunity.lua',
        'SCBackground.lua',
        'SCThreatSet.lua',
        'SCCombatThreatModel.lua',
        'SCCombatSquad.lua',
        'SCGuardPost.lua',
        'SCStairCombat.lua',
        'SCPerceptionScan.lua',
        'SCTargetRules.lua',
        'SCZombieFacts.lua',
        'SCSenses.lua',
        'SCWorkRoutes.lua',
        'SCStairTransition.lua',
        'SCNavRequest.lua',
        'SCNavigation.lua',
        'SCPositioning.lua',
        'SCCombatActionTypes.lua',
        'SCCombat.lua',
        'SCMeleeKiting.lua',
        'SCMedicalProcedures.lua',
        'SCMedicalMedicines.lua',
        'SCMedicalMaintenance.lua',
        'SCMedical.lua',
        'SCMedicalSupplies.lua',
        'SCMedicKit.lua',
        'SCScavengeLoot.lua',
        'SCEncounter.lua',
        'SCForceEntry.lua',
        'SCLogistics.lua',
        'SCLighting.lua',
        'SCHygieneClothing.lua',
        'SCNeeds.lua',
        'SCHygieneEffects.lua',
        'SCTVWatching.lua',
        'SCComputerUse.lua',
        'SCRadioListening.lua',
        'SCBandageWash.lua',
        'SCTailoring.lua',
        'SCNativeCareActions.lua',
        'SCNativeWorkout.lua',
        'SCDowntime.lua',
        'SCPersonality.lua',
        'SCPersonalItems.lua',
        'SCDiaryText.lua',
        'SCVoiceMemory.lua',
        'SCDiaryCatalog.lua',
        'SCDiaryItem.lua',
        'SCDiary.lua',
        'SCRelationship.lua',
        'SCTales.lua',
        'SCIntrusiveLines.lua',
        'SCBanter.lua',
        'SCSceneLines.lua',
        'SCFolkSceneLines.lua',
        'SCScenes.lua',
        'SCRecallLines.lua',
        'SCRecall.lua',
        'SCDeepBackground.lua',
        'SCVoiceLayers.lua',
        'SCFolkIdentity.lua',
        'SCFolkVoiceLines.lua',
        'SCFolkVoiceLinesEarly.lua',
        'SCFolkVoiceLinesGroups.lua',
        'SCFolkVoiceLinesLate.lua',
        'SCFolkFarewells.lua',
        'SCFolkVoice.lua',
        'SCWorkVoiceLines.lua',
        'SCGestures.lua',
        'SCIdle.lua',
        'SCObjectives.lua',
        'SCJournal.lua',
        'SCFarmStorage.lua',
        'SCBaseLife.lua',
        'SCFarmWork.lua',
        'SCManureWork.lua',
        'SCAnimalWork.lua',
        'SCAnimalShearing.lua',
        'SCFishing.lua',
        'SCNativeFishingNets.lua',
        'SCFishingNets.lua',
        'SCChefHeat.lua',
        'SCChefWork.lua',
        'SCQuirks.lua',
        'SCFactions.lua',
        'SCTrade.lua',
        'SCHouseholdStash.lua',
        'SCFactionRumours.lua',
        'SCFactionCollection.lua',
        'SCFactionExtortion.lua',
        'SCBanditRaidParty.lua',
        'SCBanditRaidLoot.lua',
        'SCBanditRaids.lua',
        'SCFactionLife.lua',
        'SCFactionContracts.lua',
        'SCFactionWorld.lua',
        'SCFactionBehavior.lua',
        'SCZombieTargeting.lua',
        'SCCombatTrace.lua',
        'SCZombieAttack.lua',
        'SCInfectionCrisis.lua',
        'SCAutonomy.lua',
        'SCCommands.lua',
        'SCInteraction.lua',
        'SCCompanionGifts.lua',
        'SCFactionRecruitment.lua',
        'SCRelationshipHelp.lua',
        'SCBaseAlert.lua',
        'SCDecision.lua'
    ) | ForEach-Object { Join-Path $Client $_ }
    (Join-Path $Gameplay 'base_work_fixture.lua')
    (Join-Path $Client 'SCWorkTransport.lua')
    (Join-Path $Client 'SCFloorSort.lua')
    (Join-Path $Client 'SCBandageWashing.lua')
    (Join-Path $Client 'SCMedicalVisits.lua')
    (Join-Path $Client 'SCBaseWork.lua')
}
