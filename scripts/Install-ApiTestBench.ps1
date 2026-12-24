# SPDX-License-Identifier: MIT
# Installs or removes the LF API Test Bench (tests\addons\api-test-bench), a test
# add-on for Living Fellows modders. It is never part of a release.
[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [string]$ModsRoot = (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Zomboid\mods'),
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
if (-not $ProjectRoot) { $ProjectRoot = Split-Path -Parent $PSScriptRoot }
$source = Join-Path $ProjectRoot 'tests\addons\api-test-bench'
$target = Join-Path $ModsRoot 'LFApiTestBench'

# Removes the target only when it is the bench: its mod.info names LFApiTestBench.
function Remove-Bench {
    if (-not (Test-Path -LiteralPath $target)) { return }
    $info = Join-Path $target 'mod.info'
    if (-not (Test-Path -LiteralPath $info) -or
            -not (Select-String -LiteralPath $info -Pattern '^id=LFApiTestBench$' -Quiet)) {
        throw "Refusing to remove $target`: it is not the LF API Test Bench."
    }
    Remove-Item -LiteralPath $target -Recurse -Force
}

if ($Uninstall) {
    Remove-Bench
    Write-Output "Removed the LF API Test Bench from $ModsRoot."
    return
}
if (-not (Test-Path -LiteralPath (Join-Path $source '42\mod.info'))) { throw "Bench source missing: $source" }
if (-not (Test-Path -LiteralPath $ModsRoot)) { New-Item -ItemType Directory -Path $ModsRoot | Out-Null }
Remove-Bench
Copy-Item -LiteralPath $source -Destination $target -Recurse
Remove-Item -LiteralPath (Join-Path $target 'README.md') -ErrorAction SilentlyContinue
Write-Output "Installed the LF API Test Bench to $target."
Write-Output 'Enable LF API Test Bench in the game''s mod list, load it before other Living Fellows add-ons,'
Write-Output 'then right-click the ground and pick LF API Test Bench.'
