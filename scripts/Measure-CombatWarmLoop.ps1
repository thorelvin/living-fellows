# SPDX-License-Identifier: MIT
# Measure repeated combat decisions using the stock game's Kahlua runner.
# Use this copy's fixtures to compare different checkouts via -ProjectRoot.
[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [Parameter(Mandatory)][Alias('N')][ValidateRange(0, 1000000)][int]$Iterations,
    [Parameter(Mandatory)][string]$GameRoot
)

$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 leaves $PSScriptRoot empty in CmdletBinding parameter defaults.
if (-not $ProjectRoot) { $ProjectRoot = (Split-Path -Parent $PSScriptRoot) }
$FixtureRoot = Split-Path -Parent $PSScriptRoot
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$GameRoot = (Resolve-Path -LiteralPath $GameRoot).Path
$Core = Join-Path $ProjectRoot 'tests\core'
$Gameplay = Join-Path $ProjectRoot 'tests\gameplay'
$Essential = Join-Path $ProjectRoot 'tests\essential'
$Shared = Join-Path $ProjectRoot 'LivingFellows\42\media\lua\shared'
$Client = Join-Path $ProjectRoot 'LivingFellows\42\media\lua\client'
$fixture = Join-Path $FixtureRoot 'tests\gameplay'
. (Join-Path $Essential 'Gameplay.ps1')

$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
$scratch = Join-Path $scratchRoot ('lf-combat-bench-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    $javac = & (Join-Path $PSScriptRoot 'Resolve-TestJavac.ps1')
    & $javac -d $scratch (Join-Path $fixture 'KahluaTestRunner.java')
    if ($LASTEXITCODE -ne 0) { throw 'Kahlua runner did not compile.' }

    $count = Join-Path $scratch 'combat_iterations.lua'
    [IO.File]::WriteAllText($count, ('SC_COMBAT_BENCHMARK_ITERATIONS = {0}' -f $Iterations))
    $group = Set-ScTestGroupGameOrder @{
        Name = 'combat-warm-loop'
        Files = @(Get-ScGameplayFiles) + @($count, (Join-Path $fixture 'combat_warm_loop.lua'))
    }
    $golden = Join-Path $fixture 'combat_warm_loop.golden.txt'
    $lines = @("--group $($group.Name)", "--golden $golden") + @($group.Files)
    $list = Join-Path $scratch 'combat.groups'
    [IO.File]::WriteAllLines($list, [string[]]$lines, (New-Object Text.UTF8Encoding($false)))

    Push-Location -LiteralPath $GameRoot
    try {
        $gameJar = Join-Path $GameRoot 'projectzomboid.jar'
        & (Join-Path $GameRoot 'jre64\bin\java.exe') -Xmx512m -XX:ActiveProcessorCount=2 -XX:+UseSerialGC -cp "$scratch;$gameJar" KahluaTestRunner --groups $list --benchmark-golden
        if ($LASTEXITCODE -ne 0) { throw "Combat benchmark failed (exit $LASTEXITCODE)." }
    } finally {
        Pop-Location
    }
} finally {
    $resolved = (Resolve-Path -LiteralPath $scratch).Path
    if ($resolved.StartsWith($scratchRoot + 'lf-combat-bench-', [StringComparison]::OrdinalIgnoreCase) -and
        $resolved -eq $scratch) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
