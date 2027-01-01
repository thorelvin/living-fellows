# SPDX-License-Identifier: MIT
# Sort the production slots while retaining fixture sequence and setup boundaries.
$script:ScGameLuaRanks = @{}
foreach ($path in [IO.File]::ReadLines((Join-Path $PSScriptRoot 'GameLuaOrder.txt'))) {
    $script:ScGameLuaRanks[$path] = $script:ScGameLuaRanks.Count
}

$script:ScFixtureAfter = @{
    'api_voice_collect_harness.lua' = @('SCApiWorkDefinitions.lua')
    'cleaning_mixtures_harness.lua' = @('SCCleaningSupplies.lua', 'SCNativeActions.lua')
    'gameplay_fixture.lua' = @('SCGameplayUtil.lua')
    'folk_meeting_fixture.lua' = @('SCGameplayUtil.lua')
    'faction_lifecycle_fixture.lua' = @('SCConfig.lua')
    'subsystem_restore_integrity_fixture.lua' = @('SCConfig.lua')
    'strict_copy_boundary_fixture.lua' = @('SCConfig.lua')
    'SCBaseVisualsFixture.lua' = @('SCConfig.lua')
    'oddball_loretta_fixture.lua' = @('SCConfig.lua')
    'oddball_roadside_harness.lua' = @('SCOddballKit.lua')
    'farming_lifecycle_fixture.lua' = @('SCGameplayUtil.lua')
    'home_trip_fixture.lua' = @('SCHomeTrip.lua', 'SCExpedition.lua', 'SCExpeditionIntegration.lua')
    'needs_priority_harness.lua' = @('SCNeeds.lua', 'SCSupport.lua')
    'interface_commands.lua' = @('SCUI.lua')
    'SCTerminalLockCardTests.lua' = @('SCTerminal.lua', 'SCControlUtil.lua')
    'SCTerminalLockPhase3Tests.lua' = @('SCOddballKit.lua')
    'SCUIBasePolicyTests.lua' = @('SCUI.lua')
    'SCUIFormatTests.lua' = @('SCUIFormat.lua')
    'SCUIBridgeTests.lua' = @('SCUIBridge.lua')
    'SCMedicalUITests.lua' = @('SCMedicalUI.lua')
    # The facade no longer loads these feature owners before the harnesses.
    'native_care_harness.lua' = @('SCNativeActions.lua', 'SCNativeCareActions.lua')
    'native_procedures_harness.lua' = @('SCNativeActions.lua', 'SCNativeProcedures.lua')
    'tailoring_harness.lua' = @('SCTailoring.lua', 'SCNativeCareActions.lua')
    'bandage_washing_harness.lua' = @('SCBandageWash.lua', 'SCNativeCareActions.lua', 'SCNativeActions.lua', 'SCDowntime.lua')
    'SCBaseVisualsTests.lua' = @('SCBaseVisuals.lua')
    'SCConstructionPlannerTests.lua' = @('SCConstructionPlanner.lua')
    'SCCompanionMapTests.lua' = @('SCCompanionMap.lua')
}
$script:ScFixtureBefore = @{
    'api_examples_fixture.lua' = @('SCInteractions.lua')
    'base_work_fixture.lua' = @('SCBaseWork.lua')
    'folk_meeting_fixture.lua' = @('SCFactions.lua')
    'folk_registration_fixture.lua' = @('SCFactions.lua', 'SCOddballs.lua')
    'folk_registration_refusal_fixture.lua' = @('SCOddballs.lua')
    'placed_folk_fixture.lua' = @('SCFactions.lua', 'SCOddballs.lua', 'SCFactionBehavior.lua')
    'addon_household_fixture.lua' = @('SCFactions.lua')
    'base_guard_patrol_fixture.lua' = @('SCBaseWork.lua')
    'work_transport_fixture.lua' = @('SCBaseWork.lua')
    'production_fixture.lua' = @('SCBaseWork.lua')
    'SCBuildRecipeFixture.lua' = @('SCBaseWork.lua')
    'oddball_wade_fixture.lua' = @('SCOddballWade.lua')
    'oddball_evacuation_fixture.lua' = @('SCOddballEvacuation.lua')
}

function Get-ScOrderedTestLua([hashtable]$Group, [string[]]$Files) {
    $root = [IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\') + '\'
    $privatePrefix = 'build/private-playtest/'
    $production = [Collections.Generic.List[object]]::new()
    $fixtures = [Collections.Generic.List[object]]::new()
    $loaded = @{}
    foreach ($file in $Files) {
        $full = [IO.Path]::GetFullPath($file)
        $relative = if ($full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
            $full.Substring($root.Length).Replace('\', '/')
        } else { '' }
        if ($relative.StartsWith($privatePrefix, [StringComparison]::OrdinalIgnoreCase)) {
            $relative = $relative.Substring($privatePrefix.Length)
        }
        $relative = $relative.ToLowerInvariant()
        $name = [IO.Path]::GetFileName($full)
        $replay = $loaded.ContainsKey($full) -and $Group.ReplayLua -contains $name
        if ($script:ScGameLuaRanks.ContainsKey($relative) -and -not $replay) {
            $production.Add(@{ Path = $file; Name = $name; Rank = $script:ScGameLuaRanks[$relative]; Slot = $production.Count })
            $loaded[$full] = $true
        } elseif ($relative -match '^LivingFellows/42/media/lua/(shared|client|server)/.*\.lua$' -and -not $replay) {
            throw "$($Group.Name) references Lua outside the generated order: $relative"
        } else {
            $fixtures.Add(@{ Path = $file; Name = $name; Slot = $production.Count })
        }
    }
    $needsSupplyCategories = $production.Name -cmatch '^SC(?:BaseLife|Bootstrap|Encounter|Expedition(?:Kinds|Integration)?|Logistics|UI(?:Context|Expeditions|ExpeditionPresets|HomeTrip)?)\.lua$'
    $providers = @(
        if (!$Group.NoConfig -and $production.Count -gt 0) {
            'LivingFellows/42/media/lua/shared/SCConfig.lua'
        }
        # These feature providers used to load through their core consumers.
        if ($production.Name -cmatch '^SC(?:ChefWork|ForagerWork|Preserve|TrapCraftWork|TrapperWork)\.lua$') {
            'LivingFellows/42/media/lua/shared/SCCampJobs.lua'
        }
        if ($production.Name -cmatch '^SC(?:Registry|GameplayUtil)\.lua$') {
            'LivingFellows/42/media/lua/shared/SCSpeechColors.lua'
        }
        if ($production.Name -contains 'SCFactionLife.lua') {
            'LivingFellows/42/media/lua/client/SCIdle.lua'
        }
        if ($production.Name -contains 'SCSenses.lua') {
            'LivingFellows/42/media/lua/client/SCStairCombat.lua'
        }
        if ($production.Name -cmatch '^SC(?:Bootstrap|Runtime|Combat|GuardPost|MeleeKiting)\.lua$') {
            'LivingFellows/42/media/lua/client/SCCombatActionTypes.lua'
        }
        if ($needsSupplyCategories -or $production.Name -cmatch '^(?:LivingFellowsAPI|SCSearchDefinition|SCSupplyCategories)\.lua$') {
            'LivingFellows/42/media/lua/shared/SCStableValue.lua'
            'LivingFellows/42/media/lua/shared/SCSearchDefinition.lua'
        }
        if ($needsSupplyCategories) {
            'LivingFellows/42/media/lua/client/SCSupplyCategories.lua'
        }
        if ($production.Name -cmatch '^(?:LivingFellowsAPI|SCAddonText).lua$') {
            'LivingFellows/42/media/lua/shared/SCStableValue.lua'
            'LivingFellows/42/media/lua/shared/SCAddonText.lua'
        }
        if ($production.Name -cmatch '^(?:LivingFellowsAPI|SCAddonFolk)\.lua$') {
            'LivingFellows/42/media/lua/shared/SCFolkDefinition.lua'
        }
        # API.addon installs every definition surface, even in small registration fixtures.
        if ($production.Name -contains 'LivingFellowsAPI.lua') {
            'LivingFellows/42/media/lua/shared/SCGroupDefinition.lua'
            'LivingFellows/42/media/lua/shared/SCApiDialogueDefinitions.lua'
            'LivingFellows/42/media/lua/shared/SCApiNotes.lua'
            'LivingFellows/42/media/lua/shared/SCApiNpcDefinitions.lua'
            'LivingFellows/42/media/lua/shared/SCApiPersonDefinitions13.lua'
            'LivingFellows/42/media/lua/shared/SCApiScenarioDefinitions.lua'
            'LivingFellows/42/media/lua/shared/SCApiWorkDefinitions.lua'
        }
        if ($production.Name -cmatch '^SC(?:Bootstrap|Persistence|FolkSaves)\.lua$') {
            'LivingFellows/42/media/lua/shared/SCStableValue.lua'
            'LivingFellows/42/media/lua/client/SCFolkSaves.lua'
        }
        if ($production.Name -cmatch '^SC(?:Bootstrap|Runtime|Expedition(?:Kinds|Car)?|HomeTrip)\.lua$') {
            'LivingFellows/42/media/lua/client/SCExpeditionPhases.lua'
        }
        if ($production.Name -cmatch '^SC(?:Bootstrap|Runtime|Expedition(?:Kinds|Integration|Targets|Map)?|RadioOrders|UIExpeditions)\.lua$') {
            'LivingFellows/42/media/lua/client/SCExpeditionKinds.lua'
        }
        if ($production.Name -cmatch '^SC(?:Bootstrap|Runtime|Expedition)\.lua$') {
            'LivingFellows/42/media/lua/client/SCExpeditionTrapLine.lua'
        }
        if ($production.Name -cmatch '^SC(?:Bootstrap|Runtime|Diary|TVWatching|RadioListening|Downtime(?:Study|Respect)?)\.lua$') {
            'LivingFellows/42/media/lua/client/SCDowntimeActivities.lua'
        }
        if ($production.Name -cmatch '^SC(?:Bootstrap|Runtime|Downtime(?:Respect)?)\.lua$') {
            'LivingFellows/42/media/lua/client/SCDowntimeStudy.lua'
        }
        if ($production.Name -cmatch '^SC(?:Bootstrap|Runtime|Downtime)\.lua$') {
            'LivingFellows/42/media/lua/client/SCDowntimeRespect.lua'
        }
        if ($production.Name -cmatch '^SC(?:Commands|UIContext)\.lua$') {
            'LivingFellows/42/media/lua/shared/SCOrderContract.lua'
            'LivingFellows/42/media/lua/shared/SCOrderRegistry.lua'
        }
        if ($production.Name -contains 'SCUI.lua') {
            'LivingFellows/42/media/lua/client/SCCompanionView.lua'
        }
        if ($production.Name -contains 'SCOddballVelma.lua') {
            'LivingFellows/42/media/lua/client/SCFolkMoves.lua'
        }
        if ($production.Name -contains 'SCOddballs.lua') {
            'LivingFellows/42/media/lua/client/SCOddballContract.lua'
        }
        if ($production.Name -cmatch '^SCOddball[A-Z].*\.lua$') {
            'LivingFellows/42/media/lua/client/SCDialogue.lua'
        }
        if ($production.Name -cmatch '^(?:SCOddball[A-Z].*|SCOddballs|SCTerminalLockRival)\.lua$') {
            'LivingFellows/42/media/lua/client/SCOddballKit.lua'
        }
        if ($production.Name -contains 'SCNativeActions.lua') {
            'LivingFellows/42/media/lua/client/SCNativeCarriedActions.lua'
            'LivingFellows/42/media/lua/client/SCNativeCareActions.lua'
            'LivingFellows/42/media/lua/client/SCNativeMedicalActions.lua'
            'LivingFellows/42/media/lua/client/SCNativeHabitActions.lua'
        }
        if ($production.Name -cmatch '^SC(?:NativeActions|TrapperWork|TrapCraftWork|LogYard)\.lua$') {
            'LivingFellows/42/media/lua/client/SCNativeActionSupport.lua'
        }
    )
    foreach ($relative in $providers) {
        $name = [IO.Path]::GetFileName($relative)
        if ($name -in $production.Name) { continue }
        $rank = $script:ScGameLuaRanks[$relative]
        $preceding = @($production | Where-Object { $_.Rank -lt $rank }).Count
        foreach ($fixture in $fixtures) {
            if ($fixture.Slot -gt $preceding) { $fixture.Slot++ }
        }
        $production.Add(@{ Path = (Join-Path $ProjectRoot $relative); Name = $name;
            Rank = $rank; Slot = $production.Count })
    }
    $ordered = @($production | Sort-Object -Property @{Expression = {$_.Rank}}, @{Expression = {$_.Slot}})
    $positions = @{}
    for ($index = 0; $index -lt $ordered.Count; $index++) {
        $positions[$ordered[$index].Name] = $index
    }
    $fixturesAt = @{}
    $previous = 0
    foreach ($fixture in $fixtures) {
        $minimum = $previous
        $maximum = $ordered.Count
        foreach ($module in $script:ScFixtureAfter[$fixture.Name]) {
            if ($positions.ContainsKey($module)) { $minimum = [Math]::Max($minimum, $positions[$module] + 1) }
        }
        foreach ($module in $script:ScFixtureBefore[$fixture.Name]) {
            if ($positions.ContainsKey($module)) { $maximum = [Math]::Min($maximum, $positions[$module]) }
        }
        if ($minimum -gt $maximum) {
            throw "$($Group.Name) cannot preserve setup order for $($fixture.Name)"
        }
        $slot = [Math]::Min([Math]::Max($fixture.Slot, $minimum), $maximum)
        # These two shared modules use a single setup boundary in every harness.
        if ($slot -gt 0 -and $slot -lt $ordered.Count -and
                $ordered[$slot - 1].Name -eq 'SCCustody.lua' -and
                $ordered[$slot].Name -eq 'SCCustodyWorkChecks.lua') {
            if ($slot -lt $maximum) { $slot++ }
            elseif ($slot -gt $minimum) { $slot-- }
            else { throw "$($Group.Name) splits the custody pair at $($fixture.Name)" }
        }
        if (-not $fixturesAt.ContainsKey($slot)) { $fixturesAt[$slot] = [Collections.Generic.List[string]]::new() }
        $fixturesAt[$slot].Add($fixture.Path)
        $previous = $slot
    }
    for ($index = 0; $index -le $ordered.Count; $index++) {
        if ($fixturesAt.ContainsKey($index)) { $fixturesAt[$index] }
        if ($index -lt $ordered.Count) { $ordered[$index].Path }
    }
}

function Set-ScTestGroupGameOrder([hashtable]$Group) {
    # A namespace-reset fixture can boot a second client phase while
    # retaining the previous scenario's plain Lua result for assertions.
    $sources = [Collections.Generic.List[string]]::new()
    $Group.Files = @(foreach ($file in $Group.Files) {
        if ($Group.ResetLua -contains [IO.Path]::GetFileName($file) -and $sources.Count -gt 0) {
            Get-ScOrderedTestLua $Group $sources.ToArray()
            $sources.Clear()
        }
        $sources.Add($file)
    }
    Get-ScOrderedTestLua $Group $sources.ToArray())
    return $Group
}
