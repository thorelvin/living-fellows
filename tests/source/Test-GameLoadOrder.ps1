# SPDX-License-Identifier: MIT
param(
    [string]$ProjectRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
    [string]$GameRoot = '',
    [switch]$ReduceDebt
)
$ErrorActionPreference = 'Stop'
$ProjectRoot = [IO.Path]::GetFullPath($ProjectRoot)
if (-not $GameRoot) { $GameRoot = Join-Path $ProjectRoot 'stock-game-path-placeholder' }
$OutputEncoding = New-Object Text.UTF8Encoding($false)
$Core = Join-Path $ProjectRoot 'tests/core'
$Gameplay = Join-Path $ProjectRoot 'tests/gameplay'
$UI = Join-Path $ProjectRoot 'tests/ui'
$Essential = Join-Path $ProjectRoot 'tests/essential'
$Shared = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/shared'
$Client = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/client'
. (Join-Path $Essential 'Gameplay.ps1')
$rows = foreach ($domain in @('Lifecycle', 'Behaviour', 'Cargo', 'Interface')) {
    $groups = @(& { param($domainFile) . $domainFile } (Join-Path $Essential "$domain.ps1"))
    foreach ($group in $groups) {
        [pscustomobject]@{
            id = "$domain/$($group.Name)"
            replay = @($group.ReplayLua | Where-Object { $_ })
            resets = @($group.ResetLua | Where-Object { $_ })
            files = @($group.Files | ForEach-Object { [IO.Path]::GetFullPath($_) })
        }
    }
}
$python = (Get-Command python.exe -ErrorAction Stop).Source
$arguments = @('-B', (Join-Path $PSScriptRoot 'test_game_load_order.py'), '--project', $ProjectRoot)
if ($ReduceDebt) { $arguments += '--reduce' }
ConvertTo-Json -InputObject @($rows) -Compress -Depth 5 | & $python @arguments
if ($LASTEXITCODE -ne 0) { throw "Game Lua test load order failed (exit $LASTEXITCODE)." }
