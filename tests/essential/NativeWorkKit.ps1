# SPDX-License-Identifier: MIT
# These five isolated stock Kahlua groups also drive the mutation controls.
function Get-ScNativeWorkKitGroups([string]$ProjectRoot) {
    $lua = Join-Path $ProjectRoot 'LivingFellows/42/media/lua'
    $files = @(
        (Join-Path $ProjectRoot 'tests/core/core_fixture.lua')
        foreach ($name in @('SCNamespace.lua', 'SCCall.lua', 'SCConfig.lua')) {
            Join-Path $lua ('shared/' + $name)
        }
        foreach ($name in @(
            'SCNativeActionSupport.lua',
            'SCNativeCarriedActions.lua',
            'SCNativeMedicalActions.lua',
            'SCNativeHabitActions.lua',
            'SCNativeTraversalActions.lua',
            'SCNativeVisualActions.lua',
            'SCNativeCombatActions.lua',
            'SCNativeWorkActions.lua',
            'SCNativeFireActions.lua',
            'SCNativeFishingNets.lua',
            'SCNativeMovementActions.lua',
            'SCNativeActions.lua'
        )) {
            Join-Path $lua ('client/' + $name)
        }
        (Join-Path $ProjectRoot 'tests/core/native_work_kit_harness.lua')
    )
    foreach ($case in @('invoke', 'prepare', 'restore', 'queue', 'water')) {
        @{ Name = ('native-work-kit-' + $case); Extended = $true; Files = $files }
    }
}
