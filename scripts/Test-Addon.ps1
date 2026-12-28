# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$AddonRoot,
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid',
    [ValidatePattern('^[a-zA-Z][a-zA-Z0-9_-]*$')]
    [string]$PlainTextLanguage = 'EN'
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
    # The stock runner exercises public definitions; the same text and asset passes check its report.
    # Write each native log line as it arrives so a failed boot keeps the exact refusal.
    $writer = [IO.StreamWriter]::new($log, $false, [Text.UTF8Encoding]::new($false))
    try {
        & (Join-Path $kit 'AddonHarness.ps1') -GameRoot $GameRoot -AddonRoot $addon -Kit | ForEach-Object {
            $writer.WriteLine([string]$_)
            $_
        }
    } finally {
        $writer.Dispose()
    }
    $output = Get-Content -LiteralPath $log -Encoding utf8
    & $python -B (Join-Path $kit 'text_rules.py') $log --addon-root $addon --plain-text-language $PlainTextLanguage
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
