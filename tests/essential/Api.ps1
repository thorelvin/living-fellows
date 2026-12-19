# SPDX-License-Identifier: MIT
#Requires -Version 7.0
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
    foreach ($file in Get-ChildItem -LiteralPath $Folder -Recurse -File | Sort-Object FullName) {
        $relative = [IO.Path]::GetRelativePath($Folder, $file.FullName)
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
Write-Output 'API_GATE_PASS stage=1.0 examples=2'
