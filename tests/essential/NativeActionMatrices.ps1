# SPDX-License-Identifier: MIT
# Shared fixture definitions for Extended Behaviour and the native CPU benchmark.
$matrixFamilies = @(
    'SCNativeTraversalActions.lua',
    'SCNativeVisualActions.lua',
    'SCNativeCombatActions.lua',
    'SCNativeWorkActions.lua',
    'SCNativeFireActions.lua',
    'SCNativeFishingNets.lua',
    'SCNativeMovementActions.lua'
)
$matrixShared = @(
    (Join-Path $Shared 'SCNamespace.lua'),
    (Join-Path $Shared 'SCCall.lua'),
    (Join-Path $Shared 'SCConfig.lua')
)
@{
    Name = 'native-dispatch-matrix'
    Extended = $true
    Golden = (Join-Path $Core 'native_dispatch_matrix.golden.txt')
    Files = @(
        (Join-Path $Core 'core_fixture.lua')
        (Join-Path $Core 'native_dispatch_matrix_fixture.lua')
        $matrixShared
        (Join-Path $Shared 'SCNativeList.lua')
        (Join-Path $Shared 'SCCustody.lua')
        (Join-Path $Shared 'SCCustodyWorkChecks.lua')
        foreach ($name in @('SCBedGeometry.lua', 'SCGameplayUtil.lua', 'SCTopology.lua') +
            $matrixFamilies + @('SCNativeCareActions.lua', 'SCNativeProcedures.lua',
                'SCNativeActions.lua', 'SCNativeWorkout.lua', 'SCCleaningSupplies.lua')) {
            Join-Path $Client $name
        }
        (Join-Path $Core 'native_dispatch_matrix_harness.lua')
    )
}
@{
    Name = 'native-attack-matrix'
    Extended = $true
    Golden = (Join-Path $Core 'native_attack_matrix.golden.txt')
    Files = @(
        (Join-Path $Core 'core_fixture.lua')
        $matrixShared
        foreach ($name in $matrixFamilies + @('SCNativeActions.lua', 'SCVehicle.lua')) {
            Join-Path $Client $name
        }
        (Join-Path $Core 'native_attack_matrix_harness.lua')
    )
}
@{
    Name = 'native-review-gaps'
    Extended = $true
    Files = @(
        (Join-Path $Core 'core_fixture.lua')
        (Join-Path $Core 'native_review_gaps_fixture.lua')
        $matrixShared
        (Join-Path $Shared 'SCNativeList.lua')
        (Join-Path $Shared 'SCCustody.lua')
        (Join-Path $Shared 'SCCustodyWorkChecks.lua')
        (Join-Path $Shared 'SCCampJobs.lua')
        foreach ($name in @('SCBedGeometry.lua', 'SCGameplayUtil.lua', 'SCTopology.lua') +
            $matrixFamilies + @('SCNativeCareActions.lua', 'SCNativeProcedures.lua',
                'SCNativeActions.lua', 'SCDecision.lua', 'SCGeneratorServices.lua', 'SCVehicleUpkeep.lua')) {
            Join-Path $Client $name
        }
        (Join-Path $Client 'SCCleaningSupplies.lua')
        (Join-Path $Client 'SCTrapCraftWork.lua')
        (Join-Path $Core 'native_review_gaps_harness.lua')
    )
}
@{
    Name = 'native-missing-starters'
    Extended = $true
    Golden = (Join-Path $Core 'native_missing_starters.golden.txt')
    Files = @(
        (Join-Path $Core 'core_fixture.lua')
        $matrixShared
        (Join-Path $Shared 'SCNativeList.lua')
        (Join-Path $Shared 'SCCustody.lua')
        (Join-Path $Shared 'SCCustodyWorkChecks.lua')
        (Join-Path $Shared 'SCCampJobs.lua')
        foreach ($name in @('SCBedGeometry.lua', 'SCGameplayUtil.lua', 'SCTopology.lua') +
            $matrixFamilies + @('SCNativeCareActions.lua', 'SCNativeProcedures.lua', 'SCNativeActions.lua',
                'SCVehicleUpkeep.lua', 'SCFarmStorage.lua', 'SCMedicKit.lua', 'SCManureWork.lua')) {
            Join-Path $Client $name
        }
        (Join-Path $Client 'SCFarmWork.lua')
        (Join-Path $Client 'SCCleaningSupplies.lua')
        (Join-Path $Shared 'SCForceEntryState.lua')
        (Join-Path $Client 'SCForceEntry.lua')
        (Join-Path $Core 'native_missing_starters_stock_fixture.lua')
        (Join-Path $GameRoot 'media/lua/shared/Vehicles/TimedActions/ISInflateTire.lua')
        (Join-Path $GameRoot 'media/lua/shared/Vehicles/TimedActions/ISWashVehicle.lua')
        (Join-Path $GameRoot 'media/lua/client/TimedActions/ISInventoryTransferAction.lua')
        (Join-Path $Core 'native_missing_starters_harness.lua')
    )
}
@{
    Name = 'k1-native-starter-seam'
    Extended = $true
    Files = @(
        (Join-Path $Shared 'SCNamespace.lua')
        (Join-Path $Core 'native_starters/native_starter_test_seam.lua')
        (Join-Path $Core 'native_starters/native_starter_test_seam_harness.lua')
    )
}