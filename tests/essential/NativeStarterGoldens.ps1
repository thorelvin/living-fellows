# SPDX-License-Identifier: MIT
# Companion native calls are observed inside copies of the original tests.
$nativeStarterAnchors = @{
    'actor-action-isolation' = 'lifecycle_harness.lua'
    'behaviour.native-clinical-procedures' = 'native_procedures_harness.lua'
    'behaviour.native-first-aid' = 'native_first_aid_harness.lua'
    'behaviour.native-personal-care' = 'native_care_harness.lua'
    'behaviour.native-skill-book' = 'native_skill_book_harness.lua'
    'behaviour.native-weapon-equip' = 'native_weapon_equip_harness.lua'
    'cleaning-mixtures' = 'cleaning_mixtures_harness.lua'
    'fuel-native-transfers-generator-and-delivery' = 'fuel_expedition_harness.lua'
    'log-yard-native-stacking' = 'log_yard_harness.lua'
    'native-action-contract' = 'native_action_contract_harness.lua'
    'native-drink-action' = 'native_drink_harness.lua'
    'native-review-gaps' = 'native_review_gaps_harness.lua'
    'native-smoking-action' = 'native_smoke_harness.lua'
}

$nativeStarterSeamFiles = @(
    'animal_work_harness.lua', 'bandage_washing_harness.lua', 'downtime_matrix_cleaning.lua',
    'downtime_matrix_hygiene.lua', 'fuel_expedition_harness.lua', 'lifecycle_harness.lua',
    'native_action_contract_harness.lua', 'native_care_harness.lua', 'native_clothing_harness.lua',
    'native_drink_harness.lua', 'native_first_aid_harness.lua', 'native_review_gaps_harness.lua',
    'native_skill_book_harness.lua', 'native_smoke_harness.lua', 'native_weapon_equip_harness.lua',
    'api_activity_events.lua', 'camp_craft_runner_harness.lua', 'camp_habits_harness.lua',
    'cleaning_mixtures_harness.lua', 'combat_harness.lua', 'companion_habits_harness.lua',
    'dressing_job_harness.lua', 'downtime_matrix_offers.lua', 'farming_lifecycle_fixture.lua',
    'field_work_harness.lua', 'forage_expedition_work_harness.lua', 'forager_work_harness.lua',
    'generator_refuel_fixture.lua', 'human_combat_regressions.lua', 'medical_kit_phase3_harness.lua',
    'medical_maintenance_harness.lua', 'native_missing_starters_harness.lua', 'oddball_smoker_harness.lua',
    'reading_session_fixture.lua', 'reading_session_harness.lua', 'SCBuildingServicesTests.lua',
    'trap_craft_work_harness.lua', 'trap_line_work_harness.lua', 'trapper_work_harness.lua',
    'vehicle_refuel_fixture.lua', 'vehicle_upkeep_fixture.lua', 'weapon_selection_regressions.lua'
)

function Add-ScNativeStarterSeam([hashtable]$Group) {
    foreach ($file in $Group.Files) {
        if ($nativeStarterSeamFiles -contains [IO.Path]::GetFileName($file)) {
            $seam = Join-Path $Core 'native_starters/native_starter_test_seam.lua'
            if ($Group.Files -notcontains $seam) { $Group.Files = @($seam) + $Group.Files }
            break
        }
    }
    return $Group
}

function Add-ScNativeStarterGolden([hashtable]$Group) {
    Add-ScNativeStarterSeam $Group
    $anchor = $nativeStarterAnchors[$Group.Name]
    if (!$anchor) { return }
    if ($Group.Golden) { throw "Native starter observation must preserve the original $($Group.Name) golden." }
    if (@($Group.Files | Where-Object { [IO.Path]::GetFileName($_) -ceq $anchor }).Count -ne 1) {
        throw "Expected one native starter observation anchor in $($Group.Name): $anchor"
    }

    $fixtureRoot = Join-Path $Core 'native_starters'
    $name = 'k0-' + $Group.Name.Replace('.', '-')
    @{
        Name = $name
        Extended = $true
        Golden = Join-Path $fixtureRoot ($name + '.golden.txt')
        Files = @(
            foreach ($file in $Group.Files) {
                if ([IO.Path]::GetFileName($file) -ceq $anchor) {
                    if ($Group.Files -notcontains (Join-Path $fixtureRoot 'native_starter_test_seam.lua')) {
                        Join-Path $fixtureRoot 'native_starter_test_seam.lua'
                    }
                    Join-Path $fixtureRoot 'native_starter_observer_cases.lua'
                    Join-Path $fixtureRoot 'native_starter_observer.lua'
                }
                $file
            }
            Join-Path $fixtureRoot 'native_starter_observer_finish.lua'
        )
    }
}
