# SPDX-License-Identifier: MIT
<# Loads the real LF payload and add-ons through a stock Kahlua world boot.
   -Suite checks the built-in load-order and no-op fixtures.
   With -AddonRoot, -Scenario can supply a Lua test after Runtime starts.
#>
[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid',
    [string[]]$AddonRoot = @(),
    [string]$Scenario,
    [switch]$Suite,
    [switch]$Kit,
    [ValidateSet('', 'uncached', 'server-after-init', 'changed-golden')]
    [string]$Control = ''
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 leaves $PSScriptRoot empty in CmdletBinding parameter defaults.
if (-not $ProjectRoot) { $ProjectRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) }
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$GameRoot = (Resolve-Path -LiteralPath $GameRoot).Path
$Core = Join-Path $ProjectRoot 'tests/core'
$Gameplay = Join-Path $ProjectRoot 'tests/gameplay'
$UI = Join-Path $ProjectRoot 'tests/ui'
$Essential = Join-Path $ProjectRoot 'tests/essential'
$Shared = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/shared'
$Client = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/client'
$fixtures = Join-Path $PSScriptRoot 'fixtures'
$tools = Join-Path ([IO.Path]::GetTempPath()) ('lf-addon-test-' + [Guid]::NewGuid().ToString('N'))
$jar = Join-Path $GameRoot 'projectzomboid.jar'
$java = Join-Path $GameRoot 'jre64/bin/java.exe'
$utf8 = [Text.UTF8Encoding]::new($false)
New-Item -ItemType Directory -Path $tools | Out-Null

function Invoke-AddonBoot([string]$Mode, [string]$Case, [string[]]$Mods) {
    $caseFile = if ($Case) { $Case } else { '-' }
    $javaArgs = @('-Xmx256m', '-XX:ActiveProcessorCount=2', '-XX:+UseSerialGC',
        '-cp', "$tools;$jar", 'AddonKahluaRunner', $ProjectRoot, $GameRoot, $PSScriptRoot, $Mode, $caseFile) + $Mods
    & $java @javaArgs
    if ($LASTEXITCODE -ne 0) { throw "Add-on boot $Mode failed (exit $LASTEXITCODE)." }
}

function Get-AddonGoldenGroups {
    foreach ($domain in @('Lifecycle', 'Behaviour', 'Cargo', 'Interface')) {
        & {
            param($definition)
            . $definition | Where-Object Golden
        } (Join-Path $Essential "$domain.ps1")
    }

    $iterations = Join-Path $tools 'combat_iterations.lua'
    [IO.File]::WriteAllText($iterations, 'SC_COMBAT_BENCHMARK_ITERATIONS = 8', $utf8)
    Set-ScTestGroupGameOrder @{
        Name = 'combat-warm-loop'
        Golden = Join-Path $Gameplay 'combat_warm_loop.golden.txt'
        Files = @(Get-ScGameplayFiles) + @($iterations, (Join-Path $Gameplay 'combat_warm_loop.lua'))
    }
}

function Invoke-AddonGoldens([hashtable[]]$Groups,[string]$Case,[string]$Noop) {
    $manifest = Join-Path $tools "$Case.groups"
    $sources = foreach ($group in $Groups) {
        "--group $($group.Name)"
        "--golden $($group.Golden)"
        # Keep every existing group and its fixture boundaries intact. In a
        # replay with the no-op mod, run its chunks after the LF files in
        # their matching phase and ahead of the next phase.
        $lastByPhase = @{}
        for ($index = 0; $index -lt $group.Files.Count; $index++) {
            if ([string]$group.Files[$index] -match 'LivingFellows[\\/]42[\\/]media[\\/]lua[\\/](shared|client|server)[\\/]') {
                $lastByPhase[$Matches[1]] = $index
            }
        }
        for ($index = 0; $index -lt $group.Files.Count; $index++) {
            $group.Files[$index]
            if (!$Noop) { continue }
            foreach ($phase in 'Shared','Client','Server') {
                if ($lastByPhase[$phase] -eq $index) {
                    Join-Path $Noop "42/media/lua/$($phase.ToLowerInvariant())/AddonNoop$phase.lua"
                }
            }
        }
    }
    [IO.File]::WriteAllLines($manifest, [string[]]$sources, $utf8)
    & $java -Xmx256m -XX:ActiveProcessorCount=2 -XX:+UseSerialGC -cp "$tools;$jar" KahluaTestRunner --groups $manifest
    if ($LASTEXITCODE -ne 0) { throw "Add-on golden replay $Case failed (exit $LASTEXITCODE)." }
    Write-Output "ADDON_GOLDENS_PASS case=$Case count=$($Groups.Count)"
}

try {
    if ($Kit -and !$Scenario) {
        $python = (Get-Command python.exe -ErrorAction Stop).Source
        & $python -B (Join-Path $PSScriptRoot 'kit_clothing.py') $GameRoot (Join-Path $tools 'kit-clothing.tsv')
        if ($LASTEXITCODE -ne 0) { throw 'Could not read the installed clothing slots.' }
    }
    $javac = & (Join-Path $ProjectRoot 'scripts/Resolve-TestJavac.ps1')
    $compile = @('-cp', $jar, '-d', $tools, (Join-Path $PSScriptRoot 'AddonKahluaRunner.java'),
        (Join-Path $PSScriptRoot 'AddonKitTranslations.java'),
        (Join-Path $ProjectRoot 'bridge/src/main/java/livingfellows/bridge/SCAddonTranslationText.java'),
        (Join-Path $Gameplay 'KahluaTestRunner.java'))
    & $javac @compile
    if ($LASTEXITCODE -ne 0) { throw 'Could not compile the add-on Lua driver.' }
    . (Join-Path $Essential 'Gameplay.ps1')
    Push-Location -LiteralPath $GameRoot
    try {
        $order = Join-Path $fixtures 'load-order'
        $late = Join-Path $fixtures 'late'
        $noop = Join-Path $fixtures 'noop'
        switch ($Control) {
            'uncached' {
                Invoke-AddonBoot $Control (Join-Path $PSScriptRoot 'load_order_checks.lua') @($order)
                break
            }
            'server-after-init' {
                Invoke-AddonBoot $Control (Join-Path $PSScriptRoot 'load_order_checks.lua') @($order)
                break
            }
            'changed-golden' {
                $mutant = Join-Path $tools 'noop'
                Copy-Item -LiteralPath $noop -Destination $mutant -Recurse
                $changed = "local pools = LivingFellows.Dialogue._allPoolsForTests()" + [char]10 +
                    'pools["ambient.dusk"].common = { "Changed regression line." }'
                [IO.File]::WriteAllText((Join-Path $mutant '42/media/lua/client/AddonNoopClient.lua'),
                    $changed, $utf8)
                $voice = @(Get-AddonGoldenGroups | Where-Object Name -eq 'voice-choice-replay')
                if ($voice.Count -ne 1) { throw 'Expected the frozen voice choice replay.' }
                Invoke-AddonGoldens $voice 'changed-golden' $mutant
                break
            }
            default {
                if ($Suite) {
                    Invoke-AddonBoot 'normal' '' @()
                    Invoke-AddonBoot 'normal' '' @($noop)
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'load_order_checks.lua') @($order)
                    Invoke-AddonBoot 'addon-first' (Join-Path $PSScriptRoot 'load_order_checks.lua') @($order)
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'late_checks.lua') @($late)
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'event_runtime_checks.lua') @(
                        (Join-Path $fixtures 'event-runtime'))
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'camp_job_owner_checks.lua') @()
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'save_checks.lua') @((Join-Path $fixtures 'save'))
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'save_missing_checks.lua') @()
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'task_checks.lua') @((Join-Path $fixtures 'tasks'))
                    Invoke-AddonBoot 'kit' (Join-Path $PSScriptRoot 'folk_u2_boot_checks.lua') @(
                        (Join-Path $fixtures 'folk-u2'))
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'api_folk_behavior_harness.lua') @(
                        (Join-Path $fixtures 'folk-behavior'))
                    Invoke-AddonBoot 'kit' (Join-Path $PSScriptRoot 'folk_recruited_harness.lua') @(
                        (Join-Path $fixtures 'folk-recruit'))
                    Invoke-AddonBoot 'kit' (Join-Path $PSScriptRoot 'folk_status_checks.lua') @(
                        (Join-Path $fixtures 'folk-status'))
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'definition_status_checks.lua') @(
                        (Join-Path $fixtures 'definition-status'))
                    Invoke-AddonBoot 'normal' (Join-Path $PSScriptRoot 'story_runtime_checks.lua') @(
                        (Join-Path $fixtures 'definition-status'))
                    Invoke-AddonBoot 'kit' (Join-Path $PSScriptRoot 'bench_checks.lua') @(
                        (Join-Path $fixtures 'bench-perks'), (Join-Path $ProjectRoot 'tests/addons/api-test-bench'))
                    $groups = @(Get-AddonGoldenGroups)
                    if ($groups.Count -eq 0) { throw 'No frozen golden replays found.' }
                    Invoke-AddonGoldens $groups 'baseline' ''
                    Invoke-AddonGoldens $groups 'noop' $noop
                } else {
                    $mods = @($AddonRoot | ForEach-Object { (Resolve-Path -LiteralPath $_).Path })
                    $case = if ($Scenario) { (Resolve-Path -LiteralPath $Scenario).Path }
                        elseif ($Kit) { Join-Path $PSScriptRoot 'kit_scenario.lua' }
                        else { '' }
                    $mode = if ($Kit) { 'kit' } else { 'normal' }
                    Invoke-AddonBoot $mode $case $mods
                }
            }
        }
    } finally {
        Pop-Location
    }
} finally {
    $prefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    $full = [IO.Path]::GetFullPath($tools)
    if (!$full.StartsWith($prefix + 'lf-addon-test-', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Unsafe add-on test scratch cleanup: $tools"
    }
    Remove-Item -LiteralPath $full -Recurse -Force
}
