# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [string]$ProjectRoot = ''
)

$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 leaves $PSScriptRoot empty in CmdletBinding parameter defaults.
if (-not $ProjectRoot) { $ProjectRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) }
$ProjectRoot = [IO.Path]::GetFullPath($ProjectRoot)
$Core = Join-Path $ProjectRoot 'tests\core'
$Gameplay = Join-Path $ProjectRoot 'tests\gameplay'
$UI = Join-Path $ProjectRoot 'tests\ui'
$Essential = Join-Path $ProjectRoot 'tests\essential'
$Shared = Join-Path $ProjectRoot 'LivingFellows\42\media\lua\shared'
$Client = Join-Path $ProjectRoot 'LivingFellows\42\media\lua\client'
# A path lets composition with stock Lua lists resolve without a game install.
$GameRoot = Join-Path $ProjectRoot 'stock-game-path-placeholder'
. (Join-Path $Essential 'Gameplay.ps1')

$registry = Join-Path $Shared 'SCCustody.lua'
$workChecks = Join-Path $Shared 'SCCustodyWorkChecks.lua'
$campJobs = Join-Path $Shared 'SCCampJobs.lua'
foreach ($module in @($registry, $workChecks, $campJobs)) {
    if (-not (Test-Path -LiteralPath $module -PathType Leaf)) { throw "Missing custody module $module." }
}

$required = @{}
foreach ($file in @(
    'SCPersonalItems.lua', 'SCWorkTransport.lua', 'SCBaseWork.lua', 'SCLogistics.lua',
    'SCProduction.lua', 'SCBanditRaidLoot.lua', 'SCFactionExtortion.lua',
    'SCTrade.lua', 'SCTaxiFares.lua', 'SCBaseFuel.lua'
)) {
    $required[(Join-Path $Client $file)] = $true
}
$markFile = Join-Path $ProjectRoot 'tests\source\item_marks.json'
$marks = Get-Content -LiteralPath $markFile -Raw | ConvertFrom-Json
foreach ($mark in $marks.PSObject.Properties) {
    if ($mark.Value.kind -ne 'custody') { continue }
    foreach ($owner in ($mark.Value.owner -split '\s*/\s*')) {
        if ($owner -cmatch '^SC[A-Z][A-Za-z]+$') {
            $required[(Join-Path $Client ($owner + '.lua'))] = $true
        }
    }
}

$workChecksRequired = @{}
foreach ($directory in @($Shared, $Client)) {
    $modules = Get-ChildItem -LiteralPath $directory -File -Filter 'SC*.lua'
    foreach ($use in $modules | Select-String -Pattern '\b(?:SC|LivingFellows)\.Custody\b' -List) {
        if ($use.Path -ne $registry) { $required[$use.Path] = $true }
    }
    foreach ($use in $modules | Select-String -Pattern '\b(?:(?:SC|LivingFellows)\.CustodyWorkChecks|SCCustodyWorkChecks)\b' -List) {
        if ($use.Path -ne $workChecks) {
            $required[$use.Path] = $true
            $workChecksRequired[$use.Path] = $true
        }
    }
}

$campJobsRequired = @{}
foreach ($directory in @($Shared, $Client)) {
    foreach ($use in Get-ChildItem -LiteralPath $directory -File -Filter 'SC*.lua' |
        Select-String -Pattern '\b(?:SC|LivingFellows)\.CampJobs\b' -List) {
        if ($use.Path -ne $campJobs) { $campJobsRequired[$use.Path] = $true }
    }
}

# Fixtures that replace the namespace discard the registry already loaded.
# A get-or-create assignment preserves the table and its registered claims.
$namespaceResets = @{}
foreach ($directory in @($Core, $Gameplay, $UI, $Essential)) {
    $luaFiles = Get-ChildItem -LiteralPath $directory -File -Filter '*.lua'
    foreach ($match in $luaFiles | Select-String -Pattern '^\s*LivingFellows\s*=\s*(?<value>.*)$') {
        if ($match.Matches[0].Groups['value'].Value -notmatch '^LivingFellows\s+or\s*\{') {
            $namespaceResets[$match.Path] = $true
        }
    }
}

$groupsChecked = 0
$groupsUsingCustody = 0
$groupsUsingWorkChecks = 0
$issues = [Collections.Generic.List[string]]::new()
foreach ($domain in @('Lifecycle', 'Behaviour', 'Cargo', 'Interface')) {
    # The runners resolve the same literal and composed groups.
    $groups = @(& { param($domainFile) . $domainFile } (Join-Path $Essential "$domain.ps1"))
    foreach ($group in $groups) {
        $groupsChecked += 1
        $usesCustody = $false
        $usesWorkChecks = $false
        $registryLoaded = $false
        $workChecksLoaded = $false
        $campJobsLoaded = $false
        $previousFile = $null
        $lastReset = $null
        $groupLabel = "$domain/$($group.Name)"
        foreach ($entry in $group.Files) {
            $file = [IO.Path]::GetFullPath($entry)
            if ($previousFile -eq $registry -and $file -ne $workChecks) {
                $issues.Add("$groupLabel must load SCCustodyWorkChecks.lua immediately after SCCustody.lua")
            }
            if ($namespaceResets.ContainsKey($file)) {
                $registryLoaded = $false
                $workChecksLoaded = $false
                $campJobsLoaded = $false
                $lastReset = [IO.Path]::GetFileName($file)
            }
            if ($file -eq $registry) { $registryLoaded = $true }
            if ($file -eq $campJobs) { $campJobsLoaded = $true }
            if ($file -eq $workChecks) {
                if ($previousFile -ne $registry) {
                    $issues.Add("$groupLabel loads SCCustodyWorkChecks.lua without the preceding registry")
                }
                $workChecksLoaded = $registryLoaded
            }
            $detail = if ($lastReset) { " after $lastReset reset LivingFellows" } else { '' }
            if ($required.ContainsKey($file)) {
                $usesCustody = $true
                if (-not $registryLoaded) {
                    $issues.Add("$groupLabel must load SCCustody.lua before $([IO.Path]::GetFileName($file))$detail")
                }
            }
            if ($workChecksRequired.ContainsKey($file)) {
                $usesWorkChecks = $true
                if (-not $workChecksLoaded) {
                    $issues.Add("$groupLabel must load SCCustodyWorkChecks.lua before $([IO.Path]::GetFileName($file))$detail")
                }
            }
            if ($campJobsRequired.ContainsKey($file) -and -not $campJobsLoaded) {
                $issues.Add("$groupLabel must load SCCampJobs.lua before $([IO.Path]::GetFileName($file))$detail")
            }
            $previousFile = $file
        }
        if ($previousFile -eq $registry) {
            $issues.Add("$groupLabel ends before loading SCCustodyWorkChecks.lua")
        }
        if ($usesCustody) { $groupsUsingCustody += 1 }
        if ($usesWorkChecks) { $groupsUsingWorkChecks += 1 }
    }
}

if ($issues.Count) { throw ($issues -join [Environment]::NewLine) }
Write-Output "CUSTODY_LOAD_ORDER_PASS groups=$groupsChecked custody_groups=$groupsUsingCustody targets=$($required.Count) work_checks_groups=$groupsUsingWorkChecks work_checks_targets=$($workChecksRequired.Count)"
