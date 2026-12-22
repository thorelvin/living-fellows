# SPDX-License-Identifier: MIT
# Runs scripts\Test-LuaCompile.ps1 without a receipt on a copy of the payload
# placed under a deep path, where passing every Lua file on the java.exe
# command line would exceed 40,000 characters. Exit status is the result.

[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid'
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
    $ProjectRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}
$ProjectRoot = [System.IO.Path]::GetFullPath($ProjectRoot)
$GameRoot = (Resolve-Path -LiteralPath $GameRoot -ErrorAction Stop).Path

$LuaRelative = 'LivingFellows\42\media\lua'
$SourceLua = Join-Path $ProjectRoot $LuaRelative
$RelativeFiles = @(Get-ChildItem -LiteralPath $SourceLua -Recurse -File -Filter '*.lua' |
    ForEach-Object { $_.FullName.Substring($SourceLua.Length) })
if ($RelativeFiles.Count -eq 0) { throw "No payload Lua files found under $SourceLua" }

$TemporaryRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$CaseRoot = Join-Path $TemporaryRoot ('lf-lc-' + [guid]::NewGuid().ToString('N').Substring(0, 8))

# Pick a padding folder long enough that the old command would pass more than
# 40,000 characters (each path plus quotes and a space), while the longest
# payload path stays well inside the classic 260-character limit.
function Get-CommandLength([string]$Root) {
    $total = 0
    foreach ($relative in $RelativeFiles) { $total += ($Root + '\' + $LuaRelative + $relative).Length + 3 }
    return $total
}
$Padding = ''
$DeepRoot = $CaseRoot
while ((Get-CommandLength $DeepRoot) -le 40000) {
    $Padding += 'p'
    $DeepRoot = Join-Path $CaseRoot ('deep-' + $Padding)
}
$Longest = ($RelativeFiles | ForEach-Object { ($DeepRoot + '\' + $LuaRelative + $_).Length } |
    Measure-Object -Maximum).Maximum
if ($Longest -ge 250) { throw "Deep test path would reach $Longest characters; shorten TEMP." }
$OldLength = Get-CommandLength $DeepRoot

try {
    New-Item -ItemType Directory -Path (Join-Path $DeepRoot 'tests\core') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $DeepRoot 'tests\ui') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $DeepRoot 'LivingFellows\42\media') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $ProjectRoot 'scripts') -Destination $DeepRoot -Recurse
    Copy-Item -LiteralPath (Join-Path $ProjectRoot 'tests\core\pz-runtime.json') `
        -Destination (Join-Path $DeepRoot 'tests\core')
    Copy-Item -LiteralPath (Join-Path $ProjectRoot 'tests\ui\ReflectLuaCompiler.java') `
        -Destination (Join-Path $DeepRoot 'tests\ui')
    Copy-Item -LiteralPath $SourceLua -Destination (Join-Path $DeepRoot 'LivingFellows\42\media') -Recurse

    $HostPath = (Get-Process -Id $PID).Path
    # Windows PowerShell turns redirected native stderr (for example Java's
    # "Picked up JAVA_TOOL_OPTIONS" notice) into error records; keep them as text.
    $PreviousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $Output = & $HostPath -NoProfile -ExecutionPolicy Bypass -File (Join-Path $DeepRoot 'scripts\Test-LuaCompile.ps1') `
            -ProjectRoot $DeepRoot -GameRoot $GameRoot 2>&1
        $Exit = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $PreviousPreference }
    $Text = ($Output | ForEach-Object { [string]$_ }) -join "`n"
    if ($Exit -ne 0) {
        throw "Test-LuaCompile.ps1 failed under a $OldLength-character file list (exit $Exit):`n$Text"
    }
    if ($Text -notmatch ('(?m)^LUA_COMPILE_PASS files=' + $RelativeFiles.Count + ' normal=true debug=true')) {
        throw "Test-LuaCompile.ps1 gave no pass receipt for $($RelativeFiles.Count) files:`n$Text"
    }
}
finally {
    $Resolved = [System.IO.Path]::GetFullPath($CaseRoot)
    if (-not $Resolved.StartsWith($TemporaryRoot.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing unsafe cleanup: $Resolved"
    }
    if (Test-Path -LiteralPath $Resolved) { Remove-Item -LiteralPath $Resolved -Recurse -Force }
}

Write-Output "LUA_COMPILE_LONG_PATHS_PASS files=$($RelativeFiles.Count) old-command-characters=$OldLength"
