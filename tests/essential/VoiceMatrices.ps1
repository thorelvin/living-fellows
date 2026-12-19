# SPDX-License-Identifier: MIT
# Stock Lua order is applied by Set-ScTestGroupGameOrder.
$voiceShared = @('SCNamespace', 'SCCall', 'SCConfig', 'SCNativeList', 'SCCustody', 'SCCustodyWorkChecks', 'SCCampJobs')
$voiceClient = @(
    'SCGameplayUtil', 'SCDialogue', 'SCBanter', 'SCDowntimeActivities', 'SCDowntimeStudy',
    'SCDowntimeRespect', 'SCDowntime', 'SCProduction', 'SCQuirks', 'SCTales', 'SCSceneLines',
    'SCRecallLines', 'SCRecall', 'SCDeepBackground', 'SCVoiceLayers', 'SCWorkVoiceLines',
    'SCWorkVoice', 'SCGestures', 'SCTerminalLockCrew', 'SCPowerNightCatalog', 'SCPowerNight'
)
foreach ($name in @('voice-pool-matrix', 'voice-choice-replay')) {
    $caseFile = $name.Replace('-', '_')
    @{
        Name = $name
        Extended = $true
        Golden = (Join-Path $Essential "$caseFile.golden.txt")
        Files = @(
            (Join-Path $Essential 'voice_replay_fixture.lua')
            foreach ($module in $voiceShared) { Join-Path $Shared "$module.lua" }
            foreach ($module in $voiceClient) { Join-Path $Client "$module.lua" }
            (Join-Path $Essential "${caseFile}_harness.lua")
        )
    }
}
@{
    Name = 'voice-lazy-retry'
    Extended = $true
    Files = @(
        (Join-Path $Essential 'voice_lazy_retry_dialogue_fixture.lua')
        foreach ($module in @('SCNamespace', 'SCConfig', 'SCCampJobs')) { Join-Path $Shared "$module.lua" }
        foreach ($module in @('SCGameplayUtil', 'SCDialogue', 'SCWorkVoiceLines', 'SCWorkVoice', 'SCGestures')) {
            Join-Path $Client "$module.lua"
        }
        (Join-Path $Essential 'voice_lazy_retry_harness.lua')
    )
}
@{
    Name = 'voice-registry'
    Extended = $true
    Files = @(
        foreach ($module in @('SCNamespace', 'SCCall', 'SCConfig')) { Join-Path $Shared "$module.lua" }
        foreach ($module in @('SCGameplayUtil', 'SCDialogue', 'SCVoiceLayers')) { Join-Path $Client "$module.lua" }
        (Join-Path $Essential 'voice_registry_harness.lua')
    )
}

@{
    Name = 'voice-dump'
    Extended = $true
    Files = @(
        (Join-Path $Essential 'voice_replay_fixture.lua')
        foreach ($module in $voiceShared) { Join-Path $Shared "$module.lua" }
        foreach ($module in $voiceClient) { Join-Path $Client "$module.lua" }
        foreach ($module in @('Kit', 'Bitten', 'Dads', 'Firecracker', 'GunShop',
                'Hitchhiker', 'Preacher', 'Soldier')) {
            Join-Path $Client "SCOddball$module.lua"
        }
        (Join-Path $ProjectRoot 'tests/api/voice_text_dump.lua')
        (Join-Path $Essential 'voice_dump_harness.lua')
    )
}
