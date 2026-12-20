# SPDX-License-Identifier: MIT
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
    # Tee-Object would write UTF-16 in Windows PowerShell 5.1; the text checker reads UTF-8.
    $output = @(& (Join-Path $kit 'AddonHarness.ps1') -GameRoot $GameRoot -AddonRoot $addon -Kit)
    $output
    [IO.File]::WriteAllLines($log, [string[]]$output)
    & $python -B (Join-Path $kit 'text_rules.py') $log
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    if ($output -cmatch '^ADDON_SEARCH_ITEM\t') {
        & $python -B (Join-Path $kit 'check_search_items.py') $log $GameRoot
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    if ($output -cmatch '^ADDON_FOLK_(?:ITEM|OUTFIT)\t') {
        & $python -B (Join-Path $kit 'check_folk_assets.py') $log $GameRoot
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    Write-Output 'ADDON_TEST_PASS static stock_kahlua text'
} finally {
    Remove-Item -LiteralPath $log -Force
}
