# SPDX-License-Identifier: MIT
#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$AddonRoot,
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid'
)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$kit = Join-Path $project 'tests/api'
$addon = (Resolve-Path -LiteralPath $AddonRoot).Path
$python = (Get-Command python.exe -ErrorAction Stop).Source

& $python -B (Join-Path $kit 'check_addon.py') $addon
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$log = [IO.Path]::GetTempFileName()
try {
    & (Join-Path $kit 'AddonHarness.ps1') -GameRoot $GameRoot -AddonRoot $addon -Kit |
        Tee-Object -FilePath $log
    & $python -B (Join-Path $kit 'text_rules.py') $log
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Output 'ADDON_TEST_PASS static stock_kahlua text'
} finally {
    Remove-Item -LiteralPath $log -Force
}
