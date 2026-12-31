# SPDX-License-Identifier: MIT
<# Five production checks. Groups and native tests marked Extended (the former
   on-demand suites) also run with -Release or -Extended; routine runs skip them. #>
[CmdletBinding()]
param(
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid',
    [ValidateSet('Build', 'Lifecycle', 'Behaviour', 'Cargo', 'Interface')]
    [string[]]$Check = @('Build', 'Lifecycle', 'Behaviour', 'Cargo', 'Interface'),
    [switch]$Release,
    # Run the Extended groups and native tests without -Release's packaging
    # and installer cases (for example with a focused -Check).
    [switch]$Extended,
    [switch]$Serial,
    [ValidateRange(0, 1)][int]$Jobs = 1
)
$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$order = @('Build', 'Lifecycle', 'Behaviour', 'Cargo', 'Interface')
$selected = @($order | Where-Object { $Check -contains $_ })
if ($selected.Count -eq 0) { throw 'Select at least one essential check.' }
if ($Release -and $selected.Count -ne 5) { throw '-Release requires all five checks.' }
. (Join-Path $PSScriptRoot 'ScTestRuntime.ps1')
$Core = Join-Path $ProjectRoot 'tests\core'
$Gameplay = Join-Path $ProjectRoot 'tests\gameplay'
$UI = Join-Path $ProjectRoot 'tests\ui'
$Essential = Join-Path $ProjectRoot 'tests\essential'
$Shared = Join-Path $ProjectRoot 'LivingFellows\42\media\lua\shared'
$Client = Join-Path $ProjectRoot 'LivingFellows\42\media\lua\client'
. (Join-Path $Essential 'Gameplay.ps1')
$script:ScTestJvmStarts = 0
$prepared = $false
$privatePayload = $false
$compilation = $null
$tools = Join-Path ([IO.Path]::GetTempPath()) ('sc-essential-' + [guid]::NewGuid().ToString('N'))
$logs = Join-Path $ProjectRoot ('build\test-results\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Path $tools, $logs -Force | Out-Null
$jar = Join-Path $GameRoot 'projectzomboid.jar'
$java = Join-Path $GameRoot 'jre64\bin\java.exe'
$nativeClasses = Join-Path $ProjectRoot 'build\native-bridge\classes'
$nativeJar = Join-Path $ProjectRoot 'build\native-bridge\LivingFellowsBridge.jar'
$payloadJar = Join-Path $ProjectRoot 'LivingFellows\42\media\java\LivingFellowsBridge.jar'
$hostPath = Get-ScPowerShellHost
$native = @{
    Build = @('SCNativeApiSignatureTest', 'SCBridgeLuaNumberContractTest', 'SCNativeBridgeExposureTest')
    Lifecycle = @('SCIsoPlayerControlTest', 'SCIsoCompanionControlTest',
        'SCBootstrapLifecycleTest', 'SCLightingSlotRetirementTest', 'SCLightingSlotLifecycleTest',
        'SCNativeCleanupTransactionTest', 'SCRemoteArrivalTest', 'SCVehicleSaveBarrierTest',
        'SCRescueRestoreTest', 'SCBedRestTest', 'SCBedFrameTest')
    Behaviour = @('SCCompanionFatigueTest', 'SCCompanionComfortTest', 'SCCompanionFitnessTest', 'SCWallSightTest')
    Cargo = @('SCMovementClearanceTest', 'SCCompanionDrivingTest', 'SCRoadFollowerTest', 'SCIntersectionTurnsTest')
    Interface = @('SCTerminalLogoRendererTest', 'SCBugReportDraftTest')
}
$runExtended = $Release -or $Extended
$nativeExtended = @{
    Build = @('SCAnimationContractTest', 'SCItemContainerContractTest', 'SCKahluaExposureTest')
    Lifecycle = @('SCDeferredMainThreadQueueTest', 'SCViewpointCompatibilityTest')
    Behaviour = @()
    Cargo = @('SCStreetLookupTest', 'SCFishingMapTest', 'SCRoadRouterTest')
    Interface = @('SCSpeechNameplateLiftTest', 'SCConstructionHideTest')
}
if ($runExtended) {
    foreach ($domain in @($nativeExtended.Keys)) {
        $native[$domain] = @($native[$domain]) + @($nativeExtended[$domain])
    }
}
$stubTests = @('SCBootstrapLifecycleTest', 'SCCompanionFatigueTest', 'SCCompanionComfortTest', 'SCCompanionFitnessTest', 'SCWallSightTest',
    'SCRescueRestoreTest', 'SCBedRestTest', 'SCBedFrameTest',
    'SCMovementClearanceTest', 'SCCompanionDrivingTest', 'SCRoadFollowerTest', 'SCIntersectionTurnsTest', 'SCTerminalLogoRendererTest',
    'SCDeferredMainThreadQueueTest', 'SCViewpointCompatibilityTest', 'SCStreetLookupTest', 'SCFishingMapTest',
    'SCRoadRouterTest', 'SCSpeechNameplateLiftTest', 'SCConstructionHideTest')
$plainTests = @('SCNativeApiSignatureTest', 'SCBridgeLuaNumberContractTest',
    'SCAnimationContractTest', 'SCItemContainerContractTest')

function Invoke-EssentialScript([string]$Label, [string]$Path, [string[]]$ScriptArgs = @()) {
    Invoke-ScTestCommand -FilePath $hostPath -Arguments (
        @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Path) + $ScriptArgs) `
        -LogPath (Join-Path $logs "$Label.log") -WorkingDirectory $ProjectRoot
}
function Initialize-EssentialTools {
    if ($script:prepared) { return }
    # Missing or different native runtimes are prerequisite failures, never skips.
    Invoke-EssentialScript 'runtime' (Join-Path $PSScriptRoot 'Test-PzRuntime.ps1') @('-GameRoot', $GameRoot)
    $runtimeReceipt = Get-Content -LiteralPath (Join-Path $logs 'runtime.log') -Raw
    $match = [regex]::Match($runtimeReceipt, '(?m)^PZ_RUNTIME_PASS version=(\S+) world-version=(\d+) ')
    if (-not $match.Success) { throw 'Pinned runtime validation did not produce an exact build receipt.' }
    $script:nativeRuntimeArguments = @($match.Groups[1].Value, $match.Groups[2].Value)
    Invoke-EssentialScript 'native-build' (Join-Path $PSScriptRoot 'Build-NativeBridge.ps1') @('-ProjectRoot', $ProjectRoot)
    if ((Get-FileHash -LiteralPath $nativeJar -Algorithm SHA256).Hash -ne
        (Get-FileHash -LiteralPath $payloadJar -Algorithm SHA256).Hash) {
        throw 'The committed bridge differs from the reproducible native build.'
    }
    $javac = & (Join-Path $PSScriptRoot 'Resolve-TestJavac.ps1')
    $sources = @((Join-Path $Gameplay 'KahluaTestRunner.java'), (Join-Path $UI 'ReflectLuaCompiler.java'))
    foreach ($name in @($selected | ForEach-Object { $native[$_] } | Select-Object -Unique)) {
        if ($plainTests -contains $name) { $sources += Join-Path $Core "$name.java" }
        else { $sources += Join-Path $ProjectRoot "bridge\src\test\java\livingfellows\bridge\$name.java" }
    }
    Invoke-ScTestCommand -FilePath $javac -Arguments (@('-cp', $nativeClasses, '-d', $tools) + $sources) `
        -LogPath (Join-Path $logs 'tools.log') -WorkingDirectory $ProjectRoot
    $script:prepared = $true
}
function Invoke-EssentialNative([string]$Domain) {
    foreach ($name in $native[$Domain]) {
        $class = if ($plainTests -contains $name) { $name } else { "livingfellows.bridge.$name" }
        $classpath = if ($stubTests -contains $name) { "$tools;$nativeClasses" } else { "$tools;$nativeJar;$jar" }
        $arguments = @('-cp', $classpath, $class)
        if ($name -eq 'SCIntersectionTurnsTest') {
            # Includes the full native/legacy matrix and approved timing budget.
            $fixture = Join-Path $ProjectRoot 'tests\live\fixtures\intersection-phase0-42.22.2\junctions.tsv'
            $arguments = @('-Xmx256m', '-XX:ActiveProcessorCount=2', '-XX:+UseSerialGC',
                '-DturnCheck=all', "-DturnFixturePath=$fixture") + $arguments
        }
        if ($name -eq 'SCBootstrapLifecycleTest') { $arguments += @('--agent-jar', $nativeJar) }
        if ($name -eq 'SCAnimationContractTest') { $arguments += @($GameRoot) }
        if ($name -eq 'SCNativeBridgeExposureTest') { $arguments += $script:nativeRuntimeArguments }
        Invoke-ScTestCommand -FilePath $java -Arguments $arguments `
            -LogPath (Join-Path $logs "$Domain-$name.log") -WorkingDirectory $GameRoot
    }
}
function Invoke-EssentialLua([string]$Domain) {
    $groups = @(. (Join-Path $Essential "$Domain.ps1") | Where-Object { $runExtended -or -not $_.Extended })
    if ($groups.Count -eq 0) { throw "$Domain has no production scenario groups." }
    if ($runExtended -and -not $script:privatePayload) {
        # One Extended group loads the private playtest payload's manual-spawn provider.
        Invoke-EssentialScript 'private-payload' (Join-Path $PSScriptRoot 'New-PrivatePlaytestPayload.ps1') @(
            '-ProjectRoot', $ProjectRoot)
        $script:privatePayload = $true
    }
    $lines = foreach ($group in $groups) {
        if (-not $group.Name -or -not $group.Files) { throw "Invalid $Domain source group." }
        "--group $($group.Name)"
        if ($group.Golden) { "--golden $([IO.Path]::GetFullPath($group.Golden))" }
        foreach ($file in $group.Files) {
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing $Domain source: $file" }
            [IO.Path]::GetFullPath($file)
        }
    }
    $list = Join-Path $tools "$Domain.groups"
    [IO.File]::WriteAllLines($list, [string[]]$lines, (New-Object Text.UTF8Encoding($false)))
    Invoke-ScTestCommand -FilePath $java -Arguments @('-cp', "$tools;$jar", 'KahluaTestRunner', '--groups', $list) `
        -LogPath (Join-Path $logs "$Domain-lua.log") -WorkingDirectory $GameRoot
    if ($groups.Name -contains 'voice-dump') {
        $python = (Get-Command python.exe -ErrorAction Stop).Source
        Invoke-ScTestCommand -FilePath $python -Arguments @(
            '-B', (Join-Path $ProjectRoot 'tests/api/text_rules.py'),
            (Join-Path $logs "$Domain-lua.log"), '--require-dialogue') `
            -LogPath (Join-Path $logs 'voice-text.log') -WorkingDirectory $ProjectRoot
    }
}
function Invoke-EssentialBuild {
    Invoke-EssentialScript 'source' (Join-Path $PSScriptRoot 'Test-Source.ps1') @('-Scope', 'Metadata')
    $python = (Get-Command python.exe -ErrorAction Stop).Source
    $engineNames = Join-Path $ProjectRoot 'tests\source\test_engine_call_names.py'
    Invoke-ScTestCommand -FilePath $python -Arguments @('-B', $engineNames, '--verify', '--game-root', $GameRoot) `
        -LogPath (Join-Path $logs 'engine-call-names.log') -WorkingDirectory $ProjectRoot
    $lua = @(Get-ChildItem -LiteralPath (Join-Path $ProjectRoot 'LivingFellows\42\media\lua') `
        -Recurse -File -Filter '*.lua' | Sort-Object FullName | ForEach-Object FullName)
    $inputKey = Get-ScLuaCompilationKey $ProjectRoot $GameRoot
    # Long checkout paths can exceed Windows' command-line limit. Keep the
    # real paths (also needed by the agent identity check) and let Java read them.
    foreach ($mode in @('normal', 'debug')) {
        $compilerArgs = @('-cp', "$tools;$jar", 'ReflectLuaCompiler')
        if ($mode -eq 'debug') {
            if ($runExtended) { $compilerArgs += '--debug-headroom' }
            else { $compilerArgs += '--debug-compile' }
        }
        $compilerArgs += $lua
        $argumentFile = Join-Path $tools "lua-$mode.args"
        $quotedArgs = @($compilerArgs | ForEach-Object {
            '"' + $_.Replace('\', '\\').Replace('"', '\"') + '"'
        })
        [IO.File]::WriteAllLines($argumentFile, [string[]]$quotedArgs, (New-Object Text.UTF8Encoding($false)))
        Invoke-ScTestCommand -FilePath $java -Arguments @("@$argumentFile") `
            -LogPath (Join-Path $logs "lua-$mode.log") -WorkingDirectory $GameRoot
    }
    if ($inputKey -ne (Get-ScLuaCompilationKey $ProjectRoot $GameRoot)) {
        throw 'Compilation inputs changed during the run; no package receipt was issued.'
    }
    if ($runExtended) {
        $python = (Get-Command python.exe -ErrorAction Stop).Source
        $headroom = Join-Path $ProjectRoot 'tests\source\test_kahlua_headroom.py'
        $debugLog = Join-Path $logs 'lua-debug.log'
        Invoke-ScTestCommand -FilePath $python -Arguments @($headroom, '--compare-compiler', $debugLog) `
            -LogPath (Join-Path $logs 'kahlua-headroom.log') -WorkingDirectory $ProjectRoot
    }
    $script:compilation = @{ Key = $inputKey; Normal = $true; Debug = $true }
    Invoke-EssentialNative 'Build'
    if ($runExtended) {
        # Companions dress from these stock outfits; both sexes must define them.
        [xml]$clothing = Get-Content -LiteralPath (Join-Path $GameRoot 'media\clothing\clothing.xml') -Raw -Encoding utf8
        $female = @($clothing.outfitManager.m_FemaleOutfits | ForEach-Object { [string]$_.m_Name })
        $male = @($clothing.outfitManager.m_MaleOutfits | ForEach-Object { [string]$_.m_Name })
        foreach ($outfit in @('Generic01', 'Generic02', 'Generic03', 'Generic04', 'Generic05',
                'Grunge', 'Hobbyist', 'Backpacker', 'Camper', 'Evacuee')) {
            if ($female -notcontains $outfit -or $male -notcontains $outfit) {
                throw "Required stock companion outfit is not available for both sexes: $outfit"
            }
        }
        # Builders run the compile check without a receipt; its file list must
        # not depend on the Windows command-line limit.
        Invoke-EssentialScript 'lua-compile-long-paths' (Join-Path $Core 'test_lua_compile_long_paths.ps1') @(
            '-ProjectRoot', $ProjectRoot, '-GameRoot', $GameRoot)
    }
    if ($Release) {
        Invoke-EssentialScript 'installer' (Join-Path $Core 'test_installer.ps1') @(
            '-ProjectRoot', $ProjectRoot, '-Essential', '-Jobs', '1', '-PrebuiltBridgeJar', $nativeJar)
        # Same process: the compilation receipt is a per-run object, not an
        # unchecked skip flag. Each builder rechecks the exact input hashes.
        & (Join-Path $PSScriptRoot 'Build-Workshop.ps1') -ProjectRoot $ProjectRoot -GameRoot $GameRoot `
            -SkipNativeBridge -VerifiedCompilation $script:compilation *> (Join-Path $logs 'workshop.log')
        & (Join-Path $PSScriptRoot 'Build-Standalone.ps1') -ProjectRoot $ProjectRoot -GameRoot $GameRoot `
            -SkipNativeBridge -VerifiedCompilation $script:compilation *> (Join-Path $logs 'standalone.log')
    }
}

$timer = [Diagnostics.Stopwatch]::StartNew()
$results = @()
$currentProcess = [Diagnostics.Process]::GetCurrentProcess()
$previousPriority = $currentProcess.PriorityClass
$oldJava = $env:JAVA_TOOL_OPTIONS
$oldJdk = $env:JDK_JAVA_OPTIONS
$oldJobs = $env:SC_TEST_JOBS
$env:JAVA_TOOL_OPTIONS = '-Xmx256m -XX:ActiveProcessorCount=2 -XX:+UseSerialGC'
$env:JDK_JAVA_OPTIONS = $env:JAVA_TOOL_OPTIONS
$env:SC_TEST_JOBS = '1'
try {
    try { $currentProcess.PriorityClass = [Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }
    Write-Output ('Essential checks: serial, Java heap 256 MB, two processors; live game not launched; extended scenarios {0}.' -f
        $(if ($runExtended) { 'included' } else { 'skipped' }))
    foreach ($name in $order) {
        if ($selected -notcontains $name) { $results += @{ Check = $name; Status = 'not run'; Seconds = 0 }; continue }
        $step = [Diagnostics.Stopwatch]::StartNew()
        try {
            Initialize-EssentialTools
            if ($name -eq 'Build') { Invoke-EssentialBuild }
            else {
                if ($name -eq 'Interface') {
                    Invoke-EssentialScript 'content' (Join-Path $PSScriptRoot 'Test-Source.ps1') @('-Scope', 'Content')
                    if ($runExtended) {
                        # Live probes: Kahlua compilation, fixture regressions, static contracts.
                        Invoke-EssentialScript 'live-static' (Join-Path $ProjectRoot 'tests\live\run_live_harness_static.ps1') @(
                            '-GameRoot', $GameRoot)
                    }
                }
                Invoke-EssentialNative $name
                Invoke-EssentialLua $name
                if ($name -eq 'Lifecycle' -and $runExtended) {
                    Invoke-EssentialScript 'addon-loader' (Join-Path $ProjectRoot 'tests/api/AddonHarness.ps1') @(
                        '-GameRoot', $GameRoot, '-Suite')
                    Invoke-EssentialScript 'addon-kit' (Join-Path $Essential 'Api.ps1') @(
                        '-ProjectRoot', $ProjectRoot, '-GameRoot', $GameRoot)
                }
            }
            $results += @{ Check = $name; Status = 'passed'; Seconds = $step.Elapsed.TotalSeconds }
            Write-Output ("{0}: PASS ({1:N1}s)" -f $name, $step.Elapsed.TotalSeconds)
        } catch {
            $results += @{ Check = $name; Status = 'failed'; Seconds = $step.Elapsed.TotalSeconds; Error = $_.Exception.Message }
            Write-Output ("{0}: FAIL ({1:N1}s)`n{2}" -f $name, $step.Elapsed.TotalSeconds, $_.Exception.Message)
            if (-not $script:prepared -or $name -eq 'Build') {
                foreach ($remaining in $order | Where-Object { $results.Check -notcontains $_ }) {
                    $results += @{ Check = $remaining; Status = 'not run'; Seconds = 0 }
                }
                break
            }
        }
    }
} finally {
    $timer.Stop()
    $env:JAVA_TOOL_OPTIONS = $oldJava
    $env:JDK_JAVA_OPTIONS = $oldJdk
    $env:SC_TEST_JOBS = $oldJobs
    try { $currentProcess.PriorityClass = $previousPriority } catch { }
    $prefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if (-not ([IO.Path]::GetFullPath($tools)).StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Unsafe test scratch cleanup: $tools"
    }
    Remove-Item -LiteralPath $tools -Recurse -Force
}
$summary = @{ Profile = $(if ($Release) { 'release' } elseif ($Extended) { 'extended' } else { 'routine' }); Checks = $results;
    Seconds = $timer.Elapsed.TotalSeconds; DirectJvmStarts = $script:ScTestJvmStarts; Live = 'not run' }
$summary | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $logs 'summary.json') -Encoding utf8
Write-Output ("Elapsed {0:N1}s; direct JVM launches {1}; evidence {2}" -f $timer.Elapsed.TotalSeconds, $script:ScTestJvmStarts, $logs)
if (@($results | Where-Object { $_.Status -eq 'failed' }).Count -gt 0) { throw 'Essential checks failed.' }
if ($selected.Count -eq 5) {
    Write-Output ("PROJECT_TEST_PASS checks=5 profile={0} live=false" -f $summary.Profile)
} else {
    Write-Output ("FOCUSED_TEST_PASS checks={0}/5 full-project=false live=false" -f $selected.Count)
}
