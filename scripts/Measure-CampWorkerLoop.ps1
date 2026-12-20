# SPDX-License-Identifier: MIT
# Measure actual camp worker updates against the frozen replays in stock Kahlua.
[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [Parameter(Mandatory)][string]$GameRoot,
    [ValidateRange(1, 200)][int]$Rounds = 7,
    [switch]$IncludeDowntime,
    [switch]$AllocationControl
)

$ErrorActionPreference = 'Stop'
$benchmarkRoot = Split-Path -Parent $PSScriptRoot
if (-not $ProjectRoot) { $ProjectRoot = $benchmarkRoot }
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$GameRoot = (Resolve-Path -LiteralPath $GameRoot).Path
$Core = Join-Path $ProjectRoot 'tests/core'
$Gameplay = Join-Path $ProjectRoot 'tests/gameplay'
$Essential = Join-Path $ProjectRoot 'tests/essential'
$Shared = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/shared'
$Client = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/client'
. (Join-Path $Essential 'Gameplay.ps1')
. (Join-Path $Essential 'GameLoadOrder.ps1')
$names = @('camp-worker-loop')
if ($IncludeDowntime) { $names += 'downtime-matrix' }
$groups = @(. (Join-Path $Essential 'Cargo.ps1') |
    Where-Object { $_.Name -in $names } |
    ForEach-Object { Set-ScTestGroupGameOrder $_ })
if ($groups.Count -ne $names.Count -or @($groups | Where-Object { !$_.Golden }).Count) {
    throw 'Expected the frozen worker and selected downtime groups.'
}

$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
$scratch = Join-Path $scratchRoot ('lf-camp-worker-bench-' + [Guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    $javac = & (Join-Path $PSScriptRoot 'Resolve-TestJavac.ps1')
    & $javac -d $scratch (Join-Path $benchmarkRoot 'tests/gameplay/KahluaTestRunner.java')
    if ($LASTEXITCODE -ne 0) { throw 'Kahlua runner did not compile.' }

    $settings = Join-Path $scratch 'rounds.lua'
    $control = $AllocationControl.ToString().ToLowerInvariant()
    [IO.File]::WriteAllLines($settings, [string[]]@(
        "SC_TEST_WORKER_BENCHMARK_ROUNDS = $Rounds",
        "SC_TEST_WORKER_ALLOCATION_CONTROL = $control"
    ), $utf8)
    $list = Join-Path $scratch 'camp-worker.groups'
    $files = foreach ($group in $groups) {
        "--group $($group.Name)"
        "--golden $($group.Golden)"
        $group.Files
        if ($group.Name -eq 'camp-worker-loop') {
            $settings
            Join-Path $benchmarkRoot 'tests/gameplay/camp_worker_timing_harness.lua'
        }
    }
    [IO.File]::WriteAllLines($list, [string[]]$files, $utf8)
    $gameJar = Join-Path $GameRoot 'projectzomboid.jar'
    Push-Location -LiteralPath $GameRoot
    try {
        $output = @(& (Join-Path $GameRoot 'jre64/bin/java.exe') -Xmx512m -XX:ActiveProcessorCount=2 -XX:+UseSerialGC -cp "$scratch;$gameJar" KahluaTestRunner --groups $list --benchmark-golden)
        $exitCode = $LASTEXITCODE
        $output | Write-Output
        if ($exitCode -ne 0) { throw "Camp worker benchmark failed (exit $exitCode)." }
        if (@($output | Where-Object { $_ -match '^CAMP_WORKER_TIMING group=dispatch ' }).Count -ne 1 -or
            @($output | Where-Object { $_ -match '^CAMP_WORKER_TIMING group=grid ' }).Count -ne 1) {
            throw 'Missing dispatch or role grid timing.'
        }
        if (@($output | Where-Object { $_ -match '^CAMP_WORKER_ALLOCATION group=' }).Count -ne 2) {
            throw 'Missing worker allocation measurements.'
        }
        if ($IncludeDowntime -and @($output | Where-Object { $_ -match '^GOLDEN_TIMING group=downtime-matrix ' }).Count -ne 1) {
            throw 'Missing downtime replay timing.'
        }
    } finally {
        Pop-Location
    }
} finally {
    $resolved = (Resolve-Path -LiteralPath $scratch).Path
    if ($resolved.StartsWith($scratchRoot + 'lf-camp-worker-bench-', [StringComparison]::OrdinalIgnoreCase) -and
        $resolved -eq $scratch) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
