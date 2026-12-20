# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$GameRoot
)
$ErrorActionPreference = 'Stop'
$python = (Get-Command python.exe -ErrorAction Stop).Source
$checker = Join-Path $ProjectRoot 'tests/source/test_api_surface.py'
$reference = Join-Path $ProjectRoot 'docs/api/reference.md'
& $python -B $checker --check-reference $reference
if ($LASTEXITCODE -ne 0) { throw 'API reference check failed.' }

function Get-AddonFiles([string]$Folder) {
    $root = (Resolve-Path -LiteralPath $Folder).Path.TrimEnd('\', '/')
    foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File | Sort-Object FullName) {
        $relative = $file.FullName.Substring($root.Length + 1)
        "$relative $((Get-FileHash -LiteralPath $file.FullName).Hash)"
    }
}

$kit = Join-Path $ProjectRoot 'scripts/Test-Addon.ps1'
foreach ($name in @('event-logger', 'voice-pack')) {
    $frozen = Join-Path $ProjectRoot "tests/api/fixtures/1.0/$name"
    $example = Join-Path $ProjectRoot "addons/examples/$name"
    & $kit -AddonRoot $frozen -GameRoot $GameRoot
    if ($LASTEXITCODE -ne 0) { throw "Frozen API 1.0 example failed: $name" }
    # Today's examples are exact copies of the fixtures. A later example can
    # evolve, in which case its current and frozen forms both run.
    if (((Get-AddonFiles $frozen) -join "`n") -cne ((Get-AddonFiles $example) -join "`n")) {
        & $kit -AddonRoot $example -GameRoot $GameRoot
        if ($LASTEXITCODE -ne 0) { throw "Current API example failed: $name" }
    }
}
$empty = Join-Path $ProjectRoot 'tests/api/fixtures/1.1/empty'
$emptyOutput = @(& $kit -AddonRoot $empty -GameRoot $GameRoot)
$emptyResult = $LASTEXITCODE
$emptyOutput | Write-Output
if ($emptyResult -ne 0) { throw 'Empty API 1.1 fixture failed.' }
foreach ($expected in @(
    'ADDON_KIT_SCENARIO_PASS events=0 tasks=0',
    'ADDON_KIT_REMOVAL_PASS',
    'ADDON_KIT_RESTORE_PASS',
    'VOICE_TEXT_PASS lines=0 twins=0 topics=0 errors=0 warnings=0',
    'ADDON_TEST_PASS static stock_kahlua text'
)) {
    if ($expected -cnotin $emptyOutput) { throw "Empty API 1.1 fixture did not report: $expected" }
}
Write-Output 'API_EMPTY_FIXTURE_PASS kit=1.1'
Write-Output 'API_GATE_PASS stage=1.0 examples=2'
