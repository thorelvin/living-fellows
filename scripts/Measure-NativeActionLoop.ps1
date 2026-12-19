# SPDX-License-Identifier: MIT
# Compare the real native dispatch and attack matrices in stock Kahlua.
[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [Parameter(Mandatory)][string]$GameRoot,
    [ValidateRange(0, 1000000)][int]$Iterations = 2000
)

$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 leaves $PSScriptRoot empty in CmdletBinding parameter defaults.
if (-not $ProjectRoot) { $ProjectRoot = (Split-Path -Parent $PSScriptRoot) }
$singleSample = $PSBoundParameters.ContainsKey('Iterations')
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$GameRoot = (Resolve-Path -LiteralPath $GameRoot).Path
$Core = Join-Path $ProjectRoot 'tests/core'
$Gameplay = Join-Path $ProjectRoot 'tests/gameplay'
$Essential = Join-Path $ProjectRoot 'tests/essential'
$Shared = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/shared'
$Client = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/client'
. (Join-Path $Essential 'GameLoadOrder.ps1')
$groups = @(. (Join-Path $Essential 'NativeActionMatrices.ps1') |
    Where-Object { $_.Golden } |
    ForEach-Object { Set-ScTestGroupGameOrder $_ })
if ($groups.Count -ne 2) { throw 'The native timing suite requires dispatch and attack groups.' }

$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
$scratch = Join-Path $scratchRoot ('lf-native-bench-' + [Guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Path $scratch | Out-Null

function Invoke-NativeSample([int]$Count) {
    $countFile = Join-Path $scratch 'native_iterations.lua'
    [IO.File]::WriteAllText($countFile, "SC_NATIVE_BENCHMARK_ITERATIONS = $Count", $utf8)
    $lines = foreach ($group in $groups) {
        "--group $($group.Name)"
        "--golden $($group.Golden)"
        $countFile
        $group.Files
    }
    $list = Join-Path $scratch 'native.groups'
    [IO.File]::WriteAllLines($list, [string[]]$lines, $utf8)
    $gameJar = Join-Path $GameRoot 'projectzomboid.jar'
    Push-Location -LiteralPath $GameRoot
    try {
        & (Join-Path $GameRoot 'jre64/bin/java.exe') -Xmx512m -XX:ActiveProcessorCount=2 -XX:+UseSerialGC -cp "$scratch;$gameJar" KahluaTestRunner --groups $list --benchmark-golden
        if ($LASTEXITCODE -ne 0) { throw "Native benchmark failed (exit $LASTEXITCODE)." }
    } finally {
        Pop-Location
    }
}

try {
    $javac = & (Join-Path $PSScriptRoot 'Resolve-TestJavac.ps1')
    & $javac -d $scratch (Join-Path $Gameplay 'KahluaTestRunner.java')
    if ($LASTEXITCODE -ne 0) { throw 'Kahlua runner did not compile.' }
    if ($singleSample) {
        Invoke-NativeSample $Iterations
        return
    }

    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $pattern = '^GOLDEN_TIMING group=(?<name>[\w-]+) lua_ms=(?<ms>[0-9.]+)$'
    foreach ($round in 1..5) {
        $samples = @{}
        $counts = if ($round % 2) { @(0, 2000) } else { @(2000, 0) }
        foreach ($count in $counts) {
            $measured = @{}
            foreach ($line in @(Invoke-NativeSample $count)) {
                Write-Output $line
                if ($line -match $pattern) {
                    $measured[$Matches.name] = [double]::Parse($Matches.ms, $invariant)
                }
            }
            if ($measured.Count -ne $groups.Count) { throw "Incomplete native sample $count." }
            $samples[$count] = $measured
        }
        foreach ($group in $groups) {
            $name = $group.Name
            $net = ($samples[2000][$name] - $samples[0][$name]) / 2000
            Write-Output ('NATIVE_TIMING round={0} group={1} net_ms={2}' -f
                $round, $name, $net.ToString('F6', $invariant))
        }
    }
} finally {
    $resolved = (Resolve-Path -LiteralPath $scratch).Path
    if ($resolved.StartsWith($scratchRoot + 'lf-native-bench-', [StringComparison]::OrdinalIgnoreCase) -and
        $resolved -eq $scratch) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
