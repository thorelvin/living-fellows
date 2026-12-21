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

function Add-ScNativeStarterGolden([hashtable]$Group) {
    $Group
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
                    Join-Path $fixtureRoot 'native_starter_observer_cases.lua'
                    Join-Path $fixtureRoot 'native_starter_observer.lua'
                }
                $file
            }
            Join-Path $fixtureRoot 'native_starter_observer_finish.lua'
        )
    }
}
